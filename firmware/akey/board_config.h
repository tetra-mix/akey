// AKey ボード設定
//
// Arduino IDE / arduino-cli で選んだボードに合わせて自動で切り替わる。
// キースイッチの配線先を変えた場合は AKEY_KEY_PIN を書き換える。
//
// キースイッチの配線: 片側を AKEY_KEY_PIN、もう片側を GND。内部プルアップを使う。
#pragma once

#include <Arduino.h>

#define AKEY_LED_RGB 1
#define AKEY_LED_MONO 2

// AtomS3 は画面付きと Lite でボードの種類が同じなので、ここで選ぶ。
// 1 = 画面付き AtomS3（キー G5・単色 LED G7）、0 = AtomS3 Lite（キー G1・内蔵 RGB LED）
#ifndef AKEY_ATOMS3_SCREEN
  #define AKEY_ATOMS3_SCREEN 1
#endif

#if defined(ARDUINO_M5STACK_NANOC6)
  // M5Stack NanoC6 (ESP32-C6)
  #define AKEY_BOARD_NAME "nanoc6"
  #define AKEY_KEY_PIN 1           // Grove 端子 G1（黄線）
  #define AKEY_ONBOARD_BTN_PIN 9   // 本体ボタン（キースイッチ未配線でも試せる）
  #define AKEY_LED_TYPE AKEY_LED_RGB
  #define AKEY_LED_PIN 20          // 内蔵 WS2812
  #define AKEY_LED_PWR_PIN 19      // 内蔵 RGB LED の電源制御（HIGH で ON）

#elif defined(ARDUINO_M5STACK_ATOMS3) && AKEY_ATOMS3_SCREEN
  // M5Stack AtomS3（画面付き。内蔵 RGB LED は無いので外付けの単色 LED を使う）
  #define AKEY_BOARD_NAME "atoms3"
  #define AKEY_KEY_PIN 5           // キースイッチ: G5 と GND
  #define AKEY_ONBOARD_BTN_PIN 41  // 画面の押し込みボタン
  #define AKEY_LED_TYPE AKEY_LED_MONO
  #define AKEY_LED_PIN 7           // 単色 LED: G7 → 抵抗 → LED → GND
  #define AKEY_HAS_DISPLAY 1       // 0.85 インチ 128x128 液晶（M5GFX で描画）

#elif defined(ARDUINO_M5STACK_ATOMS3)
  // M5Stack AtomS3 Lite (ESP32-S3)
  #define AKEY_BOARD_NAME "atoms3"
  #define AKEY_KEY_PIN 1           // Grove 端子 G1
  #define AKEY_ONBOARD_BTN_PIN 41
  #define AKEY_LED_TYPE AKEY_LED_RGB
  #define AKEY_LED_PIN 35          // AtomS3 Lite 内蔵 WS2812

#elif defined(ARDUINO_M5STACK_ATOM)
  // M5Stack Atom Lite / Matrix (ESP32-PICO)
  #define AKEY_BOARD_NAME "atom"
  #define AKEY_KEY_PIN 32          // Grove 端子 G32
  #define AKEY_ONBOARD_BTN_PIN 39  // 外部プルアップ付き入力専用ピン
  #define AKEY_LED_TYPE AKEY_LED_RGB
  #define AKEY_LED_PIN 27          // 内蔵 SK6812

#else
  // 汎用 ESP32 / XIAO ESP32 など。必要に応じて書き換える。
  #define AKEY_BOARD_NAME "generic"
  #define AKEY_KEY_PIN 2
  #define AKEY_ONBOARD_BTN_PIN -1
  #if defined(RGB_BUILTIN)
    #define AKEY_LED_TYPE AKEY_LED_RGB
    #define AKEY_LED_PIN RGB_BUILTIN
  #elif defined(LED_BUILTIN)
    #define AKEY_LED_TYPE AKEY_LED_MONO
    #define AKEY_LED_PIN LED_BUILTIN
    #define AKEY_LED_ACTIVE_LOW 0
  #else
    #define AKEY_LED_TYPE AKEY_LED_MONO
    #define AKEY_LED_PIN -1
    #define AKEY_LED_ACTIVE_LOW 0
  #endif
#endif

#ifndef AKEY_HAS_DISPLAY
  #define AKEY_HAS_DISPLAY 0
#endif

#ifndef AKEY_LED_ACTIVE_LOW
  #define AKEY_LED_ACTIVE_LOW 0
#endif
