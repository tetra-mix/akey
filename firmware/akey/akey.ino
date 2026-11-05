// AKey firmware v0.3.0
// キースイッチ型スマートキーホルダー — BLE GATT 周辺機器
//
// 仕様: docs/protocol.md
// 必要環境: Arduino-ESP32 コア 3.x。画面付きボード（AtomS3）のみ M5GFX ライブラリが必要
//
// 主な処理
//   - キー入力のデバウンスとジェスチャー判定（単押し / ダブルクリック / 長押し）
//   - BLE Notify によるボタンイベント送信
//   - BLE Write による LED 制御（点灯 / 点滅 / 呼吸）
//   - 未接続時のステータス表示、切断時のアドバタイズ再開
//   - 画面付きボードでは、アプリから送られた文字を表示（Display Characteristic）

#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLEUtils.h>
#include <BLE2902.h>
#include <Preferences.h>
#include <esp_mac.h>
#include <math.h>

#include "board_config.h"

#if AKEY_HAS_DISPLAY
#include <M5GFX.h>
#endif

#define AKEY_FW_VERSION "0.3.0"
#define AKEY_PROTO_VERSION 1

// ---- GATT UUID（docs/protocol.md と一致させる） ----
#define UUID_SERVICE    "6a4b0001-8c2e-4f1d-9b7a-3e5d2c1f0a00"
#define UUID_BUTTON     "6a4b0002-8c2e-4f1d-9b7a-3e5d2c1f0a00"
#define UUID_LED        "6a4b0003-8c2e-4f1d-9b7a-3e5d2c1f0a00"
#define UUID_INFO       "6a4b0004-8c2e-4f1d-9b7a-3e5d2c1f0a00"
#define UUID_CONFIG     "6a4b0005-8c2e-4f1d-9b7a-3e5d2c1f0a00"
#define UUID_DISPLAY    "6a4b0006-8c2e-4f1d-9b7a-3e5d2c1f0a00"

// ---- ボタンイベント種別 ----
enum : uint8_t {
  EVT_PRESS = 0x01,
  EVT_RELEASE = 0x02,
  EVT_CLICK = 0x10,
  EVT_DOUBLE_CLICK = 0x11,
  EVT_LONG_PRESS = 0x12,
};

// ---- LED モード ----
enum : uint8_t {
  LED_OFF = 0,
  LED_SOLID = 1,
  LED_BLINK = 2,
  LED_BREATHE = 3,
};

static const uint32_t DEBOUNCE_MS = 15;
static const uint32_t LED_TICK_MS = 10;

struct LedState {
  uint8_t mode = LED_OFF;
  uint8_t r = 0, g = 0, b = 0;
  uint16_t periodMs = 1000;
  uint8_t repeat = 0;
};

struct DeviceConfig {
  uint16_t doubleClickMs = 250;
  uint16_t longPressMs = 600;
  uint8_t brightness = 80;
  uint8_t flags = 0x01;  // bit0: 未接続時ステータス表示
};

// ---- 共有状態（BLE タスクと loop の間で受け渡す） ----
static portMUX_TYPE gMux = portMUX_INITIALIZER_UNLOCKED;
static volatile bool gConnected = false;
static volatile bool gConnectEdge = false;     // 接続した瞬間
static volatile bool gDisconnectEdge = false;  // 切断した瞬間
static volatile bool gLedDirty = false;
static LedState gLedPending;                   // BLE 書き込みで受けた値
static volatile bool gConfigDirty = false;
static DeviceConfig gConfigPending;

// ---- loop 側の状態 ----
static LedState gLed;          // 現在のアプリ指定 LED
static uint32_t gLedStartMs = 0;
static bool gAppLedActive = false;
static uint32_t gConnectFlashUntil = 0;
static DeviceConfig gConfig;

static BLEServer *gServer = nullptr;
static BLECharacteristic *gButtonChar = nullptr;
static BLECharacteristic *gLedChar = nullptr;
static BLECharacteristic *gConfigChar = nullptr;
static Preferences gPrefs;
static uint8_t gSeq = 0;
static char gDeviceId[13];

// =====================================================================
// LED 出力
// =====================================================================

static void ledWriteRaw(uint8_t r, uint8_t g, uint8_t b) {
#if AKEY_LED_TYPE == AKEY_LED_RGB
  rgbLedWrite(AKEY_LED_PIN, r, g, b);
#else
  if (AKEY_LED_PIN < 0) return;
  uint8_t v = max(r, max(g, b));
  analogWrite(AKEY_LED_PIN, AKEY_LED_ACTIVE_LOW ? 255 - v : v);
#endif
}

static uint8_t lastR = 1, lastG = 1, lastB = 1;  // 初回は必ず書く

// 画面の枠に出す色（明るさ設定をかける前。単色 LED のボードでもアプリが指定した色）
static uint8_t gFrameR = 0, gFrameG = 0, gFrameB = 0;

static void ledOutput(uint8_t r, uint8_t g, uint8_t b, float level) {
  gFrameR = (uint8_t)(r * level + 0.5f);
  gFrameG = (uint8_t)(g * level + 0.5f);
  gFrameB = (uint8_t)(b * level + 0.5f);
  float scale = level * (gConfig.brightness / 255.0f);
  uint8_t rr = (uint8_t)(r * scale + 0.5f);
  uint8_t gg = (uint8_t)(g * scale + 0.5f);
  uint8_t bb = (uint8_t)(b * scale + 0.5f);
  if (rr == lastR && gg == lastG && bb == lastB) return;  // 同じ値は書かない
  lastR = rr; lastG = gg; lastB = bb;
  ledWriteRaw(rr, gg, bb);
}

static void encodeLed(const LedState &s, uint8_t out[7]) {
  out[0] = s.mode;
  out[1] = s.r; out[2] = s.g; out[3] = s.b;
  out[4] = s.periodMs & 0xFF;
  out[5] = s.periodMs >> 8;
  out[6] = s.repeat;
}

static void publishLedState() {
  uint8_t buf[7];
  encodeLed(gLed, buf);
  gLedChar->setValue(buf, sizeof(buf));
}

static void renderLed(uint32_t now) {
  // 1) 接続直後のフラッシュ
  if ((int32_t)(gConnectFlashUntil - now) > 0) {
    ledOutput(0, 255, 0, 1.0f);
    return;
  }

  // 2) アプリから指定された LED
  if (gConnected && gAppLedActive) {
    uint16_t period = gLed.periodMs == 0 ? 1000 : gLed.periodMs;
    uint32_t elapsed = now - gLedStartMs;
    if (gLed.repeat != 0 && (gLed.mode == LED_BLINK || gLed.mode == LED_BREATHE) &&
        elapsed >= (uint32_t)period * gLed.repeat) {
      // 繰り返し終了 → 消灯
      gLed.mode = LED_OFF;
      publishLedState();
    }
    switch (gLed.mode) {
      case LED_SOLID:
        ledOutput(gLed.r, gLed.g, gLed.b, 1.0f);
        return;
      case LED_BLINK: {
        bool on = (elapsed % period) < (period / 2);
        ledOutput(gLed.r, gLed.g, gLed.b, on ? 1.0f : 0.0f);
        return;
      }
      case LED_BREATHE: {
        float phase = (float)(elapsed % period) / period;
        float level = (1.0f - cosf(phase * 2.0f * (float)M_PI)) * 0.5f;
        ledOutput(gLed.r, gLed.g, gLed.b, level);
        return;
      }
      default:
        ledOutput(0, 0, 0, 0.0f);
        return;
    }
  }

  // 3) 未接続時のステータス表示（2 秒ごとに青く短く光る）
  if (!gConnected && (gConfig.flags & 0x01)) {
    bool on = (now % 2000) < 60;
    ledOutput(0, 0, 255, on ? 1.0f : 0.0f);
    return;
  }

  ledOutput(0, 0, 0, 0.0f);
}

// =====================================================================
// 設定
// =====================================================================

static void encodeConfig(const DeviceConfig &c, uint8_t out[6]) {
  out[0] = c.doubleClickMs & 0xFF;
  out[1] = c.doubleClickMs >> 8;
  out[2] = c.longPressMs & 0xFF;
  out[3] = c.longPressMs >> 8;
  out[4] = c.brightness;
  out[5] = c.flags;
}

static void loadConfig() {
  gPrefs.begin("akey", true);
  gConfig.doubleClickMs = gPrefs.getUShort("dbl", gConfig.doubleClickMs);
  gConfig.longPressMs = gPrefs.getUShort("long", gConfig.longPressMs);
  gConfig.brightness = gPrefs.getUChar("bri", gConfig.brightness);
  gConfig.flags = gPrefs.getUChar("flags", gConfig.flags);
  gPrefs.end();
}

static void saveConfig() {
  gPrefs.begin("akey", false);
  gPrefs.putUShort("dbl", gConfig.doubleClickMs);
  gPrefs.putUShort("long", gConfig.longPressMs);
  gPrefs.putUChar("bri", gConfig.brightness);
  gPrefs.putUChar("flags", gConfig.flags);
  gPrefs.end();
}

// =====================================================================
// 画面（AKEY_HAS_DISPLAY のボードのみ）
//   アプリが文字を送っていないときはステータス画面（接続状態・デバイス名）を出す。
//   どちらの画面でも、外周の枠を LED と同じ色で光らせる。
// =====================================================================

#if AKEY_HAS_DISPLAY
static const size_t DISPLAY_TEXT_MAX = 200;

enum DispKind : uint8_t { DISP_STATUS = 0, DISP_TEXT = 1, DISP_ICON = 2, DISP_TIMER = 3 };

struct DisplayContent {
  bool active = false;       // false = ステータス画面
  uint8_t kind = DISP_STATUS;
  uint16_t fg = 0xFFFF, bg = 0x0000;
  uint8_t size = 0;          // 文字: 0 = 自動 / アイコン: アイコン番号
  uint16_t seconds = 0;      // タイマー: 受け取った時点の残り秒
  uint32_t startMs = 0;      // タイマー: 受け取った時刻（loop 側で設定）
  char text[DISPLAY_TEXT_MAX + 1] = {0};
};

static M5GFX gDisplay;
static M5Canvas gCanvas(&gDisplay);
static DisplayContent gDisp;
static DisplayContent gDispPending;
static volatile bool gDispDirty = false;
static bool gDispNeedsDraw = true;
static uint32_t gLastFrameColor = 0xFFFFFFFF;
static char gDeviceName[16];

class DisplayCallbacks : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic *c) override {
    String v = c->getValue();
    DisplayContent d;
    // [0] 種類 [1..3] 色 RGB [4..6] 背景色 RGB
    //   1 文字:     [7] 文字サイズ [8..] UTF-8
    //   2 アイコン: [7] アイコン番号 [8..] ラベル
    //   3 タイマー: [7..8] 残り秒 (u16 LE) [9..] ラベル
    // 長さ 0 でステータス画面に戻す
    const uint8_t *b = (const uint8_t *)v.c_str();
    uint8_t kind = v.length() >= 8 ? b[0] : 0;
    size_t head = kind == DISP_TIMER ? 9 : 8;
    if ((kind == DISP_TEXT || kind == DISP_ICON || kind == DISP_TIMER) && v.length() >= head) {
      d.active = true;
      d.kind = kind;
      d.fg = lgfx::color565(b[1], b[2], b[3]);
      d.bg = lgfx::color565(b[4], b[5], b[6]);
      if (kind == DISP_TIMER) d.seconds = b[7] | (b[8] << 8); else d.size = b[7];
      size_t n = min((size_t)(v.length() - head), DISPLAY_TEXT_MAX);
      memcpy(d.text, b + head, n);
      d.text[n] = 0;
    }
    portENTER_CRITICAL(&gMux);
    gDispPending = d;
    gDispDirty = true;
    portEXIT_CRITICAL(&gMux);
  }
};

static void setupDisplay() {
  gDisplay.init();
  gDisplay.setRotation(0);
  gDisplay.setBrightness(160);
  gCanvas.setColorDepth(16);
  gCanvas.createSprite(gDisplay.width(), gDisplay.height());
}

// 折り返しながら描いたときの高さ（width に収まるよう 1 文字ずつ詰める）
static int layoutText(const char *text, int width, bool draw, int y0) {
  int lineH = gCanvas.fontHeight();
  int y = y0;
  const char *p = text;
  while (*p) {
    // 1 行分（改行か幅いっぱいまで）を切り出す
    const char *start = p;
    const char *end = p;
    int w = 0;
    while (*end && *end != '\n') {
      int len = 1;
      uint8_t c = (uint8_t)*end;
      if (c >= 0xF0) len = 4; else if (c >= 0xE0) len = 3; else if (c >= 0xC0) len = 2;
      char buf[5] = {0};
      memcpy(buf, end, len);
      int cw = gCanvas.textWidth(buf);
      if (w + cw > width && end != start) break;
      w += cw;
      end += len;
    }
    if (draw) {
      String line(start, end - start);
      gCanvas.drawString(line, gCanvas.width() / 2, y);
    }
    y += lineH;
    p = (*end == '\n') ? end + 1 : end;
  }
  return y - y0;
}

static void drawTextScreen() {
  gCanvas.fillScreen(gDisp.bg);
  gCanvas.setTextColor(gDisp.fg, gDisp.bg);
  gCanvas.setTextDatum(top_center);
  gCanvas.setFont(&fonts::lgfxJapanGothicP_20);
  const int pad = 10, width = gCanvas.width() - pad * 2;
  // 自動サイズ: 収まる一番大きい倍率（1〜3）を選ぶ
  float scale = gDisp.size ? gDisp.size : 3;
  for (; scale > 1; scale -= 0.5f) {
    gCanvas.setTextSize(scale);
    if (gDisp.size || layoutText(gDisp.text, width, false, 0) <= gCanvas.height() - pad * 2) break;
  }
  gCanvas.setTextSize(scale);
  int h = layoutText(gDisp.text, width, false, 0);
  int y = max(pad, (int)(gCanvas.height() - h) / 2);
  layoutText(gDisp.text, width, true, y);
}

// アイコン（番号はアプリの DisplayIcon と共通）。中心 (cx, cy)、半径 r の範囲に描く
static void drawIcon(uint8_t id, int cx, int cy, int r, uint16_t c, uint16_t bg) {
  auto &g = gCanvas;
  auto thick = [&](int x0, int y0, int x1, int y1, int w) { g.drawWideLine(x0, y0, x1, y1, w, c); };
  switch (id) {
    case 0:  // check
      g.fillCircle(cx, cy, r, c);
      g.drawWideLine(cx - r / 2, cy, cx - r / 8, cy + r * 3 / 8, r / 5, bg);
      g.drawWideLine(cx - r / 8, cy + r * 3 / 8, cx + r / 2, cy - r / 3, r / 5, bg);
      break;
    case 1:  // cross
      g.fillCircle(cx, cy, r, c);
      g.drawWideLine(cx - r / 3, cy - r / 3, cx + r / 3, cy + r / 3, r / 5, bg);
      g.drawWideLine(cx + r / 3, cy - r / 3, cx - r / 3, cy + r / 3, r / 5, bg);
      break;
    case 2:  // alert
      g.fillTriangle(cx, cy - r, cx - r, cy + r * 3 / 4, cx + r, cy + r * 3 / 4, c);
      g.fillRoundRect(cx - r / 10, cy - r / 2, r / 5, r * 3 / 5, r / 10, bg);
      g.fillCircle(cx, cy + r / 2, r / 9, bg);
      break;
    case 3:  // play
      g.fillTriangle(cx - r / 2, cy - r * 3 / 4, cx - r / 2, cy + r * 3 / 4, cx + r * 3 / 4, cy, c);
      break;
    case 4:  // pause
      g.fillRoundRect(cx - r * 2 / 3, cy - r * 3 / 4, r / 2, r * 3 / 2, r / 8, c);
      g.fillRoundRect(cx + r / 6, cy - r * 3 / 4, r / 2, r * 3 / 2, r / 8, c);
      break;
    case 5:  // stop
      g.fillRoundRect(cx - r * 2 / 3, cy - r * 2 / 3, r * 4 / 3, r * 4 / 3, r / 6, c);
      break;
    case 6:  // mic
    case 7:  // mic_off
      g.fillRoundRect(cx - r / 3, cy - r, r * 2 / 3, r * 6 / 5, r / 3, c);
      g.fillArc(cx, cy - r / 6, r * 2 / 3, r * 2 / 3 - r / 7, 0, 180, c);
      thick(cx, cy + r / 2, cx, cy + r * 4 / 5, r / 7);
      thick(cx - r / 3, cy + r * 4 / 5, cx + r / 3, cy + r * 4 / 5, r / 7);
      if (id == 7) {
        g.drawWideLine(cx - r * 4 / 5, cy - r * 4 / 5, cx + r * 4 / 5, cy + r * 4 / 5, r / 4, bg);
        g.drawWideLine(cx - r * 4 / 5, cy - r * 4 / 5, cx + r * 4 / 5, cy + r * 4 / 5, r / 8, 0xF800);
      }
      break;
    case 8:  // bell
      g.fillCircle(cx, cy - r / 4, r * 3 / 5, c);
      g.fillRect(cx - r * 3 / 5, cy - r / 4, r * 6 / 5, r * 3 / 5, c);
      g.fillRoundRect(cx - r * 4 / 5, cy + r / 4, r * 8 / 5, r / 5, r / 10, c);
      g.fillCircle(cx, cy + r * 3 / 5, r / 6, c);
      g.fillCircle(cx, cy - r * 9 / 10, r / 8, c);
      break;
    case 9:  // heart
      g.fillCircle(cx - r * 2 / 5, cy - r / 4, r * 9 / 20, c);
      g.fillCircle(cx + r * 2 / 5, cy - r / 4, r * 9 / 20, c);
      g.fillTriangle(cx - r * 17 / 20, cy - r / 8, cx + r * 17 / 20, cy - r / 8, cx, cy + r * 4 / 5, c);
      break;
    default: {  // star
      float px[10], py[10];
      for (int i = 0; i < 10; i++) {
        float a = -PI / 2 + i * PI / 5;
        float rr = (i % 2) ? r * 0.42f : r;
        px[i] = cx + cosf(a) * rr;
        py[i] = cy + sinf(a) * rr;
      }
      for (int i = 0; i < 10; i++) {
        int j = (i + 1) % 10;
        g.fillTriangle(cx, cy, px[i], py[i], px[j], py[j], c);
      }
    }
  }
}

static void drawLabel(const char *text, int y, uint16_t color) {
  if (!*text) return;
  gCanvas.setFont(&fonts::lgfxJapanGothicP_20);
  gCanvas.setTextSize(1);
  gCanvas.setTextDatum(middle_center);
  gCanvas.setTextColor(color);
  gCanvas.drawString(text, gCanvas.width() / 2, y);
}

static void drawIconScreen() {
  gCanvas.fillScreen(gDisp.bg);
  bool label = gDisp.text[0];
  drawIcon(gDisp.size, gCanvas.width() / 2, label ? 52 : 64, label ? 34 : 42, gDisp.fg, gDisp.bg);
  drawLabel(gDisp.text, 106, TFT_WHITE);
}

// タイマーの残り秒（0 で終了）
static int timerRemaining(uint32_t now) {
  uint32_t elapsed = (now - gDisp.startMs) / 1000;
  return elapsed >= gDisp.seconds ? 0 : gDisp.seconds - elapsed;
}

static void drawTimerScreen(int remaining, bool blinkOn) {
  int cx = gCanvas.width() / 2, cy = gCanvas.height() / 2;
  if (remaining == 0) {
    gCanvas.fillScreen(blinkOn ? gDisp.fg : gDisp.bg);
    uint16_t c = blinkOn ? gDisp.bg : gDisp.fg;
    gCanvas.setFont(&fonts::lgfxJapanGothicP_20);
    gCanvas.setTextSize(1.5);
    gCanvas.setTextDatum(middle_center);
    gCanvas.setTextColor(c);
    gCanvas.drawString("おわり", cx, gDisp.text[0] ? cy - 12 : cy);
    gCanvas.setTextSize(1);
    if (gDisp.text[0]) gCanvas.drawString(gDisp.text, cx, cy + 22);
    return;
  }
  gCanvas.fillScreen(gDisp.bg);
  float ratio = gDisp.seconds ? (float)remaining / gDisp.seconds : 0;
  gCanvas.fillArc(cx, cy, 56, 48, 0, 360, 0x2945);
  if (ratio > 0) gCanvas.fillArc(cx, cy, 56, 48, -90, -90 + 360 * ratio, gDisp.fg);
  char buf[8];
  snprintf(buf, sizeof(buf), "%d:%02d", remaining / 60, remaining % 60);
  gCanvas.setFont(&fonts::Font4);
  gCanvas.setTextSize(1);
  gCanvas.setTextDatum(middle_center);
  gCanvas.setTextColor(TFT_WHITE);
  gCanvas.drawString(buf, cx, gDisp.text[0] ? cy - 8 : cy);
  if (gDisp.text[0]) {
    gCanvas.setFont(&fonts::lgfxJapanGothicP_16);
    gCanvas.setTextColor(gDisp.fg);
    gCanvas.drawString(gDisp.text, cx, cy + 20);
  }
}

static void drawStatusScreen() {
  gCanvas.fillScreen(TFT_BLACK);
  gCanvas.setTextDatum(middle_center);
  gCanvas.setFont(&fonts::lgfxJapanGothicP_20);
  gCanvas.setTextSize(1);
  gCanvas.setTextColor(TFT_WHITE);
  gCanvas.drawString("AKey", gCanvas.width() / 2, 44);
  gCanvas.setTextColor(0x8410);
  gCanvas.drawString(gDeviceName + 5, gCanvas.width() / 2, 68);  // "AKey-" の後ろ
  gCanvas.setTextColor(gConnected ? 0x07E0 : 0xFD20);
  gCanvas.drawString(gConnected ? "接続中" : "接続待ち", gCanvas.width() / 2, 96);
}

// 毎フレーム呼ぶ。内容が変わったときと、枠の色（LED）が変わったときだけ転送する
static int gTimerShown = -1;
static bool gTimerBlink = false;

// 終わったタイマーをキー操作で消す
static void dismissFinishedTimer() {
  if (gDisp.active && gDisp.kind == DISP_TIMER && timerRemaining(millis()) == 0) {
    gDisp = DisplayContent();
    gDispNeedsDraw = true;
  }
}

static void renderDisplay(uint8_t r, uint8_t g, uint8_t b) {
  uint32_t now = millis();
  if (gDispDirty) {
    portENTER_CRITICAL(&gMux);
    gDisp = gDispPending;
    gDispDirty = false;
    portEXIT_CRITICAL(&gMux);
    gDisp.startMs = now;
    gTimerShown = -1;
    gDispNeedsDraw = true;
  }
  if (gDisp.active && gDisp.kind == DISP_TIMER) {
    int rem = timerRemaining(now);
    bool blink = rem == 0 && ((now / 500) % 2);
    if (rem != gTimerShown || (rem == 0 && blink != gTimerBlink)) {
      gTimerShown = rem;
      gTimerBlink = blink;
      gDispNeedsDraw = true;
    }
  }
  uint32_t frame = ((uint32_t)r << 16) | ((uint32_t)g << 8) | b;
  if (!gDispNeedsDraw && frame == gLastFrameColor) return;
  if (gDispNeedsDraw) {
    if (!gDisp.active) drawStatusScreen();
    else if (gDisp.kind == DISP_ICON) drawIconScreen();
    else if (gDisp.kind == DISP_TIMER) drawTimerScreen(gTimerShown, gTimerBlink);
    else drawTextScreen();
    gDispNeedsDraw = false;
  }
  gLastFrameColor = frame;
  uint16_t fc = frame ? lgfx::color565(r, g, b) : (gDisp.active ? gDisp.bg : (uint16_t)TFT_BLACK);
  for (int i = 0; i < 4; i++) gCanvas.drawRect(i, i, gCanvas.width() - i * 2, gCanvas.height() - i * 2, fc);
  gCanvas.pushSprite(0, 0);
}
#endif

// =====================================================================
// BLE
// =====================================================================

class ServerCallbacks : public BLEServerCallbacks {
  void onConnect(BLEServer *server) override {
    gConnected = true;
    gConnectEdge = true;
  }
  void onDisconnect(BLEServer *server) override {
    gConnected = false;
    gDisconnectEdge = true;
  }
};

class LedCallbacks : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic *c) override {
    String v = c->getValue();
    if (v.length() < 4) return;  // 不正な長さは無視
    const uint8_t *d = (const uint8_t *)v.c_str();
    LedState s;
    s.mode = d[0] <= LED_BREATHE ? d[0] : LED_OFF;
    s.r = d[1]; s.g = d[2]; s.b = d[3];
    s.periodMs = v.length() >= 6 ? (uint16_t)(d[4] | (d[5] << 8)) : 1000;
    s.repeat = v.length() >= 7 ? d[6] : 0;
    portENTER_CRITICAL(&gMux);
    gLedPending = s;
    gLedDirty = true;
    portEXIT_CRITICAL(&gMux);
  }
};

class ConfigCallbacks : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic *c) override {
    String v = c->getValue();
    if (v.length() < 6) return;
    const uint8_t *d = (const uint8_t *)v.c_str();
    DeviceConfig cfg;
    cfg.doubleClickMs = min((uint16_t)(d[0] | (d[1] << 8)), (uint16_t)1000);
    cfg.longPressMs = constrain((uint16_t)(d[2] | (d[3] << 8)), (uint16_t)200, (uint16_t)5000);
    cfg.brightness = d[4];
    cfg.flags = d[5];
    portENTER_CRITICAL(&gMux);
    gConfigPending = cfg;
    gConfigDirty = true;
    portEXIT_CRITICAL(&gMux);
  }
};

static void sendButtonEvent(uint8_t type, uint16_t durationMs) {
  uint8_t buf[4] = {type, gSeq++, (uint8_t)(durationMs & 0xFF), (uint8_t)(durationMs >> 8)};
  gButtonChar->setValue(buf, sizeof(buf));
  if (gConnected) gButtonChar->notify();
  Serial.printf("[btn] type=0x%02x seq=%u dur=%u\n", type, buf[1], durationMs);
}

static void setupBle() {
  uint8_t mac[6] = {0};
  esp_read_mac(mac, ESP_MAC_BT);
  snprintf(gDeviceId, sizeof(gDeviceId), "%02x%02x%02x%02x%02x%02x",
           mac[0], mac[1], mac[2], mac[3], mac[4], mac[5]);
  char name[16];
  snprintf(name, sizeof(name), "AKey-%02X%02X", mac[4], mac[5]);
#if AKEY_HAS_DISPLAY
  memcpy(gDeviceName, name, sizeof(name));
#endif

  BLEDevice::init(name);
  gServer = BLEDevice::createServer();
  gServer->setCallbacks(new ServerCallbacks());

  BLEService *svc = gServer->createService(UUID_SERVICE);

  gButtonChar = svc->createCharacteristic(
      UUID_BUTTON, BLECharacteristic::PROPERTY_READ | BLECharacteristic::PROPERTY_NOTIFY);
#ifdef CONFIG_BLUEDROID_ENABLED
  gButtonChar->addDescriptor(new BLE2902());  // NimBLE では自動で追加される
#endif
  uint8_t initialBtn[4] = {0, 0, 0, 0};
  gButtonChar->setValue(initialBtn, sizeof(initialBtn));

  gLedChar = svc->createCharacteristic(
      UUID_LED, BLECharacteristic::PROPERTY_READ | BLECharacteristic::PROPERTY_WRITE |
                    BLECharacteristic::PROPERTY_WRITE_NR);
  gLedChar->setCallbacks(new LedCallbacks());
  publishLedState();

  BLECharacteristic *infoChar =
      svc->createCharacteristic(UUID_INFO, BLECharacteristic::PROPERTY_READ);
  String info = String("{\"proto\":") + AKEY_PROTO_VERSION + ",\"fw\":\"" AKEY_FW_VERSION
                "\",\"board\":\"" AKEY_BOARD_NAME "\",\"id\":\"" + gDeviceId +
                "\",\"led\":\"" + (AKEY_LED_TYPE == AKEY_LED_RGB ? "rgb" : "mono") + "\"" +
                (AKEY_HAS_DISPLAY ? ",\"display\":\"128x128\"" : "") + "}";
  infoChar->setValue(info);

  gConfigChar = svc->createCharacteristic(
      UUID_CONFIG, BLECharacteristic::PROPERTY_READ | BLECharacteristic::PROPERTY_WRITE);
  gConfigChar->setCallbacks(new ConfigCallbacks());
  uint8_t cfgBuf[6];
  encodeConfig(gConfig, cfgBuf);
  gConfigChar->setValue(cfgBuf, sizeof(cfgBuf));

#if AKEY_HAS_DISPLAY
  BLECharacteristic *dispChar = svc->createCharacteristic(
      UUID_DISPLAY, BLECharacteristic::PROPERTY_WRITE | BLECharacteristic::PROPERTY_WRITE_NR);
  dispChar->setCallbacks(new DisplayCallbacks());
#endif

  svc->start();

  BLEAdvertising *adv = BLEDevice::getAdvertising();
  adv->addServiceUUID(UUID_SERVICE);
  adv->setScanResponse(true);
  BLEDevice::startAdvertising();
  Serial.printf("[ble] advertising as %s (id=%s)\n", name, gDeviceId);
}

// =====================================================================
// キー入力とジェスチャー判定
// =====================================================================

struct KeyState {
  bool stable = false;       // デバウンス後の押下状態
  bool raw = false;
  uint32_t rawChangedAt = 0;
  uint32_t pressedAt = 0;
  uint32_t releasedAt = 0;
  bool longFired = false;
  bool clickPending = false;  // 1 回目の単押しがダブルクリック待ち
  bool secondPress = false;   // 現在の押下が 2 回目
};
static KeyState gKey;

static bool readKeyRaw() {
  bool pressed = digitalRead(AKEY_KEY_PIN) == LOW;
#if AKEY_ONBOARD_BTN_PIN >= 0
  pressed = pressed || digitalRead(AKEY_ONBOARD_BTN_PIN) == LOW;
#endif
  return pressed;
}

static void onKeyDown(uint32_t now) {
  gKey.pressedAt = now;
  gKey.longFired = false;
  if (gKey.clickPending) {
    gKey.clickPending = false;
    gKey.secondPress = true;
  } else {
    gKey.secondPress = false;
  }
  sendButtonEvent(EVT_PRESS, 0);
#if AKEY_HAS_DISPLAY
  dismissFinishedTimer();
#endif
}

static void onKeyUp(uint32_t now) {
  uint32_t held = now - gKey.pressedAt;
  gKey.releasedAt = now;
  sendButtonEvent(EVT_RELEASE, (uint16_t)min(held, (uint32_t)0xFFFF));
  if (gKey.longFired) {
    gKey.secondPress = false;
    return;
  }
  if (gKey.secondPress) {
    gKey.secondPress = false;
    sendButtonEvent(EVT_DOUBLE_CLICK, 0);
  } else if (gConfig.doubleClickMs == 0) {
    sendButtonEvent(EVT_CLICK, 0);
  } else {
    gKey.clickPending = true;
  }
}

static void updateKey(uint32_t now) {
  bool raw = readKeyRaw();
  if (raw != gKey.raw) {
    gKey.raw = raw;
    gKey.rawChangedAt = now;
  }
  if (raw != gKey.stable && now - gKey.rawChangedAt >= DEBOUNCE_MS) {
    gKey.stable = raw;
    if (raw) onKeyDown(now); else onKeyUp(now);
  }

  // 長押し（押している最中に閾値で発火）
  if (gKey.stable && !gKey.longFired && now - gKey.pressedAt >= gConfig.longPressMs) {
    gKey.longFired = true;
    if (gKey.secondPress) {
      // 1 回押した後の長押し: 1 回目を単押しとして確定させてから長押し
      sendButtonEvent(EVT_CLICK, 0);
      gKey.secondPress = false;
    }
    sendButtonEvent(EVT_LONG_PRESS, (uint16_t)min(now - gKey.pressedAt, (uint32_t)0xFFFF));
  }

  // ダブルクリック待ちのタイムアウト → 単押し確定
  if (gKey.clickPending && !gKey.stable && now - gKey.releasedAt >= gConfig.doubleClickMs) {
    gKey.clickPending = false;
    sendButtonEvent(EVT_CLICK, 0);
  }
}

// =====================================================================
// setup / loop
// =====================================================================

void setup() {
  Serial.begin(115200);
  delay(50);
  Serial.println("\n[akey] firmware " AKEY_FW_VERSION " board=" AKEY_BOARD_NAME);

  pinMode(AKEY_KEY_PIN, INPUT_PULLUP);
#if AKEY_ONBOARD_BTN_PIN >= 0
  pinMode(AKEY_ONBOARD_BTN_PIN, INPUT_PULLUP);
#endif
#ifdef AKEY_LED_PWR_PIN
  pinMode(AKEY_LED_PWR_PIN, OUTPUT);
  digitalWrite(AKEY_LED_PWR_PIN, HIGH);
#endif
#if AKEY_LED_TYPE == AKEY_LED_MONO
  if (AKEY_LED_PIN >= 0) pinMode(AKEY_LED_PIN, OUTPUT);
#endif

  loadConfig();
  ledOutput(0, 0, 0, 0.0f);
#if AKEY_HAS_DISPLAY
  setupDisplay();
#endif
  setupBle();

  gKey.raw = gKey.stable = readKeyRaw();  // 起動時に押されていてもイベントにしない
}

void loop() {
  uint32_t now = millis();

  if (gConnectEdge) {
    gConnectEdge = false;
    gConnectFlashUntil = now + 300;
    gAppLedActive = false;
    Serial.println("[ble] connected");
#if AKEY_HAS_DISPLAY
    gDispNeedsDraw = true;
#endif
  }
  if (gDisconnectEdge) {
    gDisconnectEdge = false;
    gAppLedActive = false;
    gLed = LedState();
    publishLedState();
    gKey.clickPending = false;
#if AKEY_HAS_DISPLAY
    gDisp = DisplayContent();  // 再接続時にアプリが送り直す
    gDispNeedsDraw = true;
#endif
    delay(100);  // スタックの切断処理を待ってから再アドバタイズ
    BLEDevice::startAdvertising();
    Serial.println("[ble] disconnected, advertising again");
  }

  if (gLedDirty) {
    portENTER_CRITICAL(&gMux);
    LedState s = gLedPending;
    gLedDirty = false;
    portEXIT_CRITICAL(&gMux);
    gLed = s;
    gLedStartMs = now;
    gAppLedActive = true;
    gConnectFlashUntil = 0;
    publishLedState();
  }

  if (gConfigDirty) {
    portENTER_CRITICAL(&gMux);
    DeviceConfig c = gConfigPending;
    gConfigDirty = false;
    portEXIT_CRITICAL(&gMux);
    gConfig = c;
    saveConfig();
    uint8_t buf[6];
    encodeConfig(gConfig, buf);
    gConfigChar->setValue(buf, sizeof(buf));
    lastR = lastG = lastB = 1;  // 明るさ変更を即反映
  }

  updateKey(now);
  renderLed(now);
#if AKEY_HAS_DISPLAY
  renderDisplay(gFrameR, gFrameG, gFrameB);
#endif
  delay(LED_TICK_MS);
}
