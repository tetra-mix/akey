// AKEY BLASTER — 1 つのキーで遊ぶ連打シューティング
//
// 砲台の狙いは左右に勝手に振れる。キーを押すたびに 1 発撃つ。
// 速く連打するほど弾が強くなる（RAPID → FEVER）。長押しして離すと NOVA（全体攻撃）。
// 入力は AKey（blaster.py が中継する /events）、スペースキー、クリック・タップのどれでもよい。

'use strict';

// ---------------------------------------------------------------------------
// 基本設定
// ---------------------------------------------------------------------------
const VW = 600; // 論理的な画面の幅
const VH = 900; // 論理的な画面の高さ
const TURRET_Y = VH - 92;
const DANGER_Y = VH - 150; // 敵がここを越えるとシールドが減る
const MAX_SHIELD = 5;
const CHARGE_START = 0.35; // 長押しがこの秒数を越えたら溜め始める
const CHARGE_FULL = 1.1; // NOVA が撃てるまでの秒数
const RAPID_CPS = 5; // 1 秒あたりの押下数
const FEVER_CPS = 8;

const COLORS = {
  cyan: '#38e8ff',
  magenta: '#ff3df2',
  yellow: '#ffe14d',
  orange: '#ff9a2e',
  green: '#4dff9a',
  red: '#ff4d6d',
  white: '#ffffff',
  violet: '#a77bff',
};

const canvas = document.getElementById('game');
const ctx = canvas.getContext('2d');
let dpr = 1;
let scale = 1;
let offX = 0;
let offY = 0;

function resize() {
  dpr = Math.min(window.devicePixelRatio || 1, 2);
  canvas.width = Math.floor(innerWidth * dpr);
  canvas.height = Math.floor(innerHeight * dpr);
  scale = Math.min(innerWidth / VW, innerHeight / VH);
  offX = (innerWidth - VW * scale) / 2;
  offY = (innerHeight - VH * scale) / 2;
}
addEventListener('resize', resize);
resize();

const rand = (a, b) => a + Math.random() * (b - a);
const clamp = (v, a, b) => Math.max(a, Math.min(b, v));
const lerp = (a, b, t) => a + (b - a) * t;

// ---------------------------------------------------------------------------
// 音（WebAudio で合成。素材ファイルは使わない）
// ---------------------------------------------------------------------------
const Sound = {
  ctx: null,
  master: null,
  muted: localStorage.getItem('blaster.muted') === '1',
  noiseBuf: null,

  unlock() {
    if (this.ctx) {
      if (this.ctx.state === 'suspended') this.ctx.resume();
      return;
    }
    const AC = window.AudioContext || window.webkitAudioContext;
    if (!AC) return;
    this.ctx = new AC();
    this.master = this.ctx.createGain();
    this.master.gain.value = this.muted ? 0 : 0.5;
    const comp = this.ctx.createDynamicsCompressor();
    this.master.connect(comp).connect(this.ctx.destination);
    const len = this.ctx.sampleRate * 0.5;
    this.noiseBuf = this.ctx.createBuffer(1, len, this.ctx.sampleRate);
    const d = this.noiseBuf.getChannelData(0);
    for (let i = 0; i < len; i++) d[i] = Math.random() * 2 - 1;
  },

  get ready() {
    return this.ctx && this.ctx.state === 'running';
  },

  toggleMute() {
    this.muted = !this.muted;
    localStorage.setItem('blaster.muted', this.muted ? '1' : '0');
    if (this.master) this.master.gain.value = this.muted ? 0 : 0.5;
  },

  tone(type, f0, f1, dur, vol = 0.2, delay = 0) {
    if (!this.ready) return;
    const t = this.ctx.currentTime + delay;
    const o = this.ctx.createOscillator();
    const g = this.ctx.createGain();
    o.type = type;
    o.frequency.setValueAtTime(f0, t);
    o.frequency.exponentialRampToValueAtTime(Math.max(20, f1), t + dur);
    g.gain.setValueAtTime(vol, t);
    g.gain.exponentialRampToValueAtTime(0.0001, t + dur);
    o.connect(g).connect(this.master);
    o.start(t);
    o.stop(t + dur + 0.02);
  },

  noise(dur, vol = 0.3, freq = 1200, delay = 0) {
    if (!this.ready) return;
    const t = this.ctx.currentTime + delay;
    const s = this.ctx.createBufferSource();
    s.buffer = this.noiseBuf;
    const f = this.ctx.createBiquadFilter();
    f.type = 'lowpass';
    f.frequency.setValueAtTime(freq, t);
    f.frequency.exponentialRampToValueAtTime(80, t + dur);
    const g = this.ctx.createGain();
    g.gain.setValueAtTime(vol, t);
    g.gain.exponentialRampToValueAtTime(0.0001, t + dur);
    s.connect(f).connect(g).connect(this.master);
    s.start(t);
    s.stop(t + dur + 0.02);
  },

  shoot(cps, level) {
    const base = 440 + Math.min(cps, 14) * 45;
    this.tone(level === 2 ? 'sawtooth' : 'square', base * 1.6, base, 0.06, level === 2 ? 0.07 : 0.06);
  },
  hit() { this.noise(0.04, 0.12, 4000); },
  kill(big) {
    this.noise(big ? 0.5 : 0.18, big ? 0.5 : 0.25, big ? 900 : 2400);
    this.tone('triangle', big ? 220 : 660, big ? 40 : 110, big ? 0.5 : 0.16, 0.18);
  },
  damage() {
    this.tone('square', 140, 50, 0.35, 0.28);
    this.noise(0.3, 0.3, 600);
  },
  level(up) {
    const notes = up ? [523, 659, 784, 1047] : [392, 330];
    notes.forEach((f, i) => this.tone('square', f, f, 0.09, 0.1, i * 0.05));
  },
  nova() {
    this.noise(1.2, 0.6, 3000);
    this.tone('sawtooth', 880, 40, 1.0, 0.25);
  },
  charge(p) { this.tone('sine', 200 + p * 600, 220 + p * 640, 0.05, 0.05); },
  clear() {
    [523, 659, 784, 1047, 1319].forEach((f, i) => this.tone('triangle', f, f, 0.25, 0.12, i * 0.07));
  },
  boss() {
    [110, 104, 98].forEach((f, i) => this.tone('sawtooth', f, f * 0.98, 0.45, 0.2, i * 0.45));
  },
  tick() { this.tone('square', 1200, 1200, 0.03, 0.05); },
  go() { this.tone('square', 1568, 1568, 0.25, 0.12); },
  select() { this.tone('triangle', 880, 1320, 0.12, 0.12); },
};

// ---------------------------------------------------------------------------
// AKey とのやりとり（blaster.py 経由、または Mac アプリ版の中継）
// ---------------------------------------------------------------------------
const AKey = {
  status: { app: false, device: null, connection: 'disconnected' },
  bridge: false,
  lastLedKey: '',
  // Mac アプリ版（macos/）では、アプリが WKWebView の messageHandlers で中継する
  native: window.webkit?.messageHandlers?.akey ?? null,

  connect() {
    if (this.native) {
      this.bridge = true;
      return;
    }
    if (!window.EventSource || location.protocol === 'file:') return;
    const es = new EventSource('/events');
    es.addEventListener('open', () => { this.bridge = true; });
    es.addEventListener('error', () => { this.bridge = false; });
    es.addEventListener('status', (e) => this.receive('status', JSON.parse(e.data)));
    es.addEventListener('button', (e) => this.receive('button', JSON.parse(e.data)));
  },

  /** 中継からの知らせ（Mac アプリ版はアプリがこれを直接呼ぶ） */
  receive(kind, d) {
    if (kind === 'status') this.status = d;
    else if (kind === 'button') {
      if (d.event === 'press') Input.press('akey');
      else if (d.event === 'release') Input.release('akey');
    }
  },

  get deviceName() {
    return this.status.connection === 'connected' && this.status.device ? this.status.device.name : null;
  },

  post(path, body) {
    if (!this.bridge) return;
    if (this.native) {
      this.native.postMessage({ type: path.slice(1), body });
      return;
    }
    fetch(path, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) })
      .catch(() => {});
  },

  led(mode, color, periodMs = 1000) {
    const body = mode === 'off' ? { mode: 'off' } : { mode, color, periodMs };
    const key = JSON.stringify(body);
    if (key === this.lastLedKey) return;
    this.lastLedKey = key;
    this.post('/led', body);
  },

  display(content) {
    this.post('/display', content);
  },
};

// ---------------------------------------------------------------------------
// 入力（AKey・キーボード・クリックをまとめる）
// ---------------------------------------------------------------------------
const Input = {
  down: new Set(), // 押している入力元
  presses: [], // 最近の押下時刻（連打速度の計算用）
  pressedAt: 0,

  get held() {
    return this.down.size > 0;
  },

  press(source) {
    Sound.unlock();
    if (this.down.has(source)) return;
    const wasHeld = this.held;
    this.down.add(source);
    if (wasHeld) return;
    const now = performance.now();
    this.pressedAt = now;
    this.presses.push(now);
    Game.onPress(now);
  },

  release(source) {
    if (!this.down.delete(source) || this.held) return;
    Game.onRelease((performance.now() - this.pressedAt) / 1000);
  },

  /** 直近 1 秒の押下数 */
  cps(now) {
    while (this.presses.length && now - this.presses[0] > 1000) this.presses.shift();
    return this.presses.length;
  },
};

const PRESS_KEYS = new Set(['Space', 'Enter', 'KeyZ', 'KeyX', 'ArrowUp']);
addEventListener('keydown', (e) => {
  if (e.code === 'KeyM') {
    Sound.unlock();
    Sound.toggleMute();
    return;
  }
  if (Game.state === 'title' && (e.code === 'ArrowLeft' || e.code === 'ArrowRight')) {
    Sound.unlock();
    Game.titleChoice = e.code === 'ArrowLeft' ? 0 : 1;
    Game.titleTimer = 0;
    Game.titleManual = true;
    Sound.tick();
    return;
  }
  if (!PRESS_KEYS.has(e.code)) return;
  e.preventDefault();
  if (!e.repeat) Input.press('key');
});
addEventListener('keyup', (e) => {
  if (PRESS_KEYS.has(e.code)) Input.release('key');
});
canvas.addEventListener('pointerdown', (e) => {
  e.preventDefault();
  Input.press('pointer');
});
addEventListener('pointerup', () => Input.release('pointer'));
addEventListener('pointercancel', () => Input.release('pointer'));
addEventListener('blur', () => {
  for (const s of [...Input.down]) if (s !== 'akey') Input.release(s);
});

// ---------------------------------------------------------------------------
// 背景の星
// ---------------------------------------------------------------------------
const stars = Array.from({ length: 170 }, () => ({
  x: Math.random(),
  y: Math.random(),
  z: Math.random() * 0.9 + 0.1,
}));

function drawStars(dt, speed) {
  ctx.save();
  ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
  const g = ctx.createRadialGradient(innerWidth / 2, innerHeight * 0.3, 0, innerWidth / 2, innerHeight * 0.3, innerHeight);
  g.addColorStop(0, '#0d1030');
  g.addColorStop(1, '#03040a');
  ctx.fillStyle = g;
  ctx.fillRect(0, 0, innerWidth, innerHeight);
  for (const s of stars) {
    s.y += dt * speed * s.z * 0.08;
    if (s.y > 1) {
      s.y -= 1;
      s.x = Math.random();
    }
    const len = Math.max(1, speed * s.z * 0.007);
    ctx.globalAlpha = 0.25 + s.z * 0.6;
    ctx.fillStyle = s.z > 0.8 ? '#bfe9ff' : '#8090c0';
    ctx.fillRect(s.x * innerWidth, s.y * innerHeight, s.z * 1.8, len * s.z * 1.8 + 1);
  }
  ctx.restore();
}

// ---------------------------------------------------------------------------
// 描画の小道具
// ---------------------------------------------------------------------------
function glow(color, blur) {
  ctx.shadowColor = color;
  ctx.shadowBlur = blur;
}

function poly(x, y, r, n, rot) {
  ctx.beginPath();
  for (let i = 0; i < n; i++) {
    const a = rot + (i / n) * Math.PI * 2;
    const px = x + Math.cos(a) * r;
    const py = y + Math.sin(a) * r;
    if (i === 0) ctx.moveTo(px, py);
    else ctx.lineTo(px, py);
  }
  ctx.closePath();
}

function text(str, x, y, size, color, align = 'center', weight = 800, blur = 14) {
  ctx.font = `${weight} ${size}px -apple-system, "Hiragino Sans", "Helvetica Neue", sans-serif`;
  ctx.textAlign = align;
  ctx.textBaseline = 'middle';
  glow(color, blur);
  ctx.fillStyle = color;
  ctx.fillText(str, x, y);
  ctx.shadowBlur = 0;
}

function hsl(h, s = 100, l = 60) {
  return `hsl(${h % 360}, ${s}%, ${l}%)`;
}

// ---------------------------------------------------------------------------
// 敵の種類
// ---------------------------------------------------------------------------
const ENEMY_TYPES = {
  drone: { hp: 1, r: 15, speed: [55, 85], score: 100, color: COLORS.cyan, sides: 3, damage: 1 },
  zig: { hp: 2, r: 16, speed: [50, 70], score: 200, color: COLORS.green, sides: 4, damage: 1 },
  dart: { hp: 1, r: 10, speed: [200, 250], score: 150, color: COLORS.yellow, sides: 3, damage: 1 },
  tank: { hp: 8, r: 28, speed: [32, 42], score: 600, color: COLORS.orange, sides: 6, damage: 2 },
  orb: { hp: 4, r: 18, speed: [0, 0], score: 1000, color: '#ffd700', sides: 8, damage: 0 },
};

// ---------------------------------------------------------------------------
// ゲーム本体
// ---------------------------------------------------------------------------
const Game = {
  state: 'title', // title / play / over / mash / mashOver
  t: 0,
  stateT: 0,
  titleChoice: 0,
  titleTimer: 0,
  titleManual: false,

  // プレイ中
  score: 0,
  shownScore: 0,
  shield: MAX_SHIELD,
  wave: 1,
  waveT: 0,
  spawnQueue: [],
  waveSpawned: false,
  banner: null,
  bombs: 2,
  kills: 0,
  combo: 0,
  comboT: 0,
  maxCombo: 0,
  maxCps: 0,
  level: 0, // 0 = 通常, 1 = RAPID, 2 = FEVER
  feverHold: 0,
  aimPhase: 0,
  aim: 0,
  recoil: 0,
  charge: 0,
  chargeTick: 0,
  shake: 0,
  hitStop: 0,
  flash: 0,
  dangerFlash: 0,
  bullets: [],
  enemies: [],
  particles: [],
  floaters: [],
  rings: [],
  boss: null,
  newRecord: false,

  // 10 秒連打
  mashCount: 0,
  mashPerSec: [],
  mashStart: 0,

  best: Number(localStorage.getItem('blaster.best') || 0),
  bestMash: Number(localStorage.getItem('blaster.bestMash') || 0),

  // ---------------------------------------------------------------------------
  setState(s) {
    this.state = s;
    this.stateT = 0;
    this.deviceUpdateT = 0;
    if (s === 'title') {
      this.titleTimer = 0;
      this.titleManual = false;
      AKey.led('breathe', COLORS.cyan, 2400);
      AKey.display({ text: 'AKEY\nBLASTER', fg: COLORS.cyan });
    }
  },

  startPlay() {
    Object.assign(this, {
      score: 0, shownScore: 0, shield: MAX_SHIELD, wave: 0, bombs: 2, kills: 0, combo: 0, comboT: 0,
      maxCombo: 0, maxCps: 0, level: 0, feverHold: 0, aimPhase: 0, charge: 0, bullets: [], enemies: [],
      particles: [], floaters: [], rings: [], boss: null, newRecord: false, shake: 0, flash: 0,
    });
    Input.presses.length = 0;
    this.setState('play');
    this.nextWave();
    Sound.go();
  },

  startMash() {
    this.mashCount = 0;
    this.mashPerSec = [];
    this.mashStart = 0;
    this.particles = [];
    this.rings = [];
    Input.presses.length = 0;
    this.setState('mash');
    AKey.led('solid', COLORS.yellow);
    AKey.display({ text: 'READY', fg: COLORS.yellow });
  },

  // ---------------------------------------------------------------------------
  // 入力
  // ---------------------------------------------------------------------------
  onPress(now) {
    switch (this.state) {
      case 'title':
        Sound.select();
        this.flash = 0.4;
        if (this.titleChoice === 0) this.startPlay();
        else this.startMash();
        break;
      case 'play':
        this.fire(now);
        break;
      case 'mash':
        if (this.stateT >= 3 && this.stateT < 13) {
          this.mashCount++;
          const sec = Math.floor(this.stateT - 3);
          this.mashPerSec[sec] = (this.mashPerSec[sec] || 0) + 1;
          this.rings.push({ x: VW / 2, y: VH / 2 - 40, r: 60, max: 220, life: 0.35, t: 0, color: hsl(this.mashCount * 7) });
          for (let i = 0; i < 6; i++) this.spark(VW / 2, VH / 2 - 40, hsl(this.mashCount * 7), 260);
          Sound.shoot(Input.cps(performance.now()), 1);
          this.shake = Math.min(this.shake + 0.08, 0.5);
        }
        break;
      case 'over':
      case 'mashOver':
        // 連打の勢いですぐに画面が変わらないよう、少し待ってから受け付ける
        if (this.stateT > 1.6) {
          Sound.select();
          this.setState('title');
        }
        break;
    }
  },

  onRelease(heldSec) {
    if (this.state !== 'play') return;
    if (this.charge >= 1 && this.bombs > 0) this.nova();
    this.charge = 0;
  },

  // ---------------------------------------------------------------------------
  // 攻撃
  // ---------------------------------------------------------------------------
  fire(now) {
    const cps = Input.cps(now);
    this.maxCps = Math.max(this.maxCps, cps);
    const lvl = this.level;
    const speed = 950 + lvl * 120;
    const angles = lvl === 2 ? [-0.13, 0, 0.13] : [0];
    const offsets = lvl >= 1 ? [-9, 9] : [0];
    const hue = (this.t * 400) % 360;
    for (const da of angles) {
      for (const ox of lvl === 2 ? [0] : offsets) {
        const a = this.aim + da;
        const sx = VW / 2 + Math.cos(a) * ox + Math.sin(a) * 34;
        const sy = TURRET_Y - Math.cos(a) * 34 + Math.sin(a) * ox;
        this.bullets.push({
          x: sx, y: sy, vx: Math.sin(a) * speed, vy: -Math.cos(a) * speed,
          dmg: lvl === 0 ? 1 : lvl === 1 ? 1.2 : 1.5,
          r: lvl === 2 ? 6 : lvl === 1 ? 5 : 4,
          pierce: lvl === 2 ? 1 : 0,
          color: lvl === 2 ? hsl(hue) : lvl === 1 ? COLORS.orange : COLORS.cyan,
          hit: new Set(),
        });
      }
    }
    this.recoil = 1;
    Sound.shoot(cps, lvl);
    // 銃口の火花
    const mx = VW / 2 + Math.sin(this.aim) * 40;
    const my = TURRET_Y - Math.cos(this.aim) * 40;
    for (let i = 0; i < 3; i++) this.spark(mx, my, lvl === 2 ? hsl(hue) : COLORS.white, 160, this.aim);
  },

  nova() {
    this.bombs--;
    this.charge = 0;
    this.rings.push({ x: VW / 2, y: TURRET_Y, r: 20, max: 1100, life: 0.9, t: 0, color: COLORS.magenta, nova: true, width: 18 });
    this.flash = 1;
    this.shake = 1;
    Sound.nova();
    this.floater(VW / 2, TURRET_Y - 120, 'NOVA!', COLORS.magenta, 46);
    AKey.led('blink', COLORS.magenta, 120);
    this.ledHoldT = 0.8;
  },

  // ---------------------------------------------------------------------------
  // ウェーブ
  // ---------------------------------------------------------------------------
  nextWave() {
    this.wave++;
    this.waveT = 0;
    this.waveSpawned = false;
    const w = this.wave;
    const q = [];
    if (w % 5 === 0) {
      this.banner = { text: `WAVE ${w}`, sub: 'WARNING — BOSS', color: COLORS.red, t: 0 };
      q.push({ at: 2.2, type: 'boss' });
      Sound.boss();
    } else {
      this.banner = { text: `WAVE ${w}`, sub: w === 1 ? '連打で撃ちまくれ！' : '', color: COLORS.cyan, t: 0 };
      const count = 8 + w * 4;
      const span = 14 + w * 1.2;
      for (let i = 0; i < count; i++) {
        const r = Math.random();
        let type = 'drone';
        if (w >= 2 && r < 0.25) type = 'zig';
        if (w >= 3 && r > 0.82) type = 'dart';
        if (w >= 4 && r > 0.93) type = 'tank';
        q.push({ at: 1.8 + (i / count) * span + rand(-0.3, 0.3), type, x: rand(50, VW - 50) });
      }
      // 隊列（横一列で降りてくる）
      if (w >= 2) {
        const at = 1.8 + span * 0.5;
        for (let i = 0; i < 6; i++) q.push({ at: at + i * 0.08, type: 'drone', x: 80 + i * 88 });
      }
      if (w >= 3 && Math.random() < 0.7) q.push({ at: rand(4, span), type: 'orb' });
    }
    this.spawnQueue = q.sort((a, b) => a.at - b.at);
  },

  spawn(s) {
    const w = this.wave;
    if (s.type === 'boss') {
      const n = Math.floor(w / 5);
      const hp = 140 + n * 90;
      this.boss = {
        x: VW / 2, y: -120, hp, maxHp: hp, r: 70, rot: 0, t: 0, flash: 0, spawnT: 2, n,
        color: n % 2 ? COLORS.magenta : COLORS.violet,
      };
      return;
    }
    const def = ENEMY_TYPES[s.type];
    // 序盤はゆっくり、ウェーブが進むほど速く
    const speedUp = 1 + (w - 1) * 0.08;
    const e = {
      type: s.type, x: s.x ?? rand(50, VW - 50), y: -30, hp: def.hp * (1 + Math.floor((w - 1) / 5) * 0.5),
      r: def.r, vy: rand(...def.speed) * speedUp, rot: rand(0, Math.PI * 2), spin: rand(-2, 2), t: rand(0, 6),
      flash: 0, baseX: 0,
    };
    e.maxHp = e.hp;
    e.baseX = e.x;
    if (s.type === 'orb') {
      const fromLeft = Math.random() < 0.5;
      e.x = fromLeft ? -30 : VW + 30;
      e.y = rand(90, 200);
      e.vx = (fromLeft ? 1 : -1) * 110;
      e.vy = 0;
    }
    this.enemies.push(e);
  },

  // ---------------------------------------------------------------------------
  // 演出
  // ---------------------------------------------------------------------------
  spark(x, y, color, speed = 220, dir = null) {
    if (this.particles.length > 700) return;
    const a = dir === null ? rand(0, Math.PI * 2) : dir - Math.PI / 2 + rand(-0.6, 0.6);
    const v = rand(0.3, 1) * speed;
    this.particles.push({ x, y, vx: Math.cos(a) * v, vy: Math.sin(a) * v, life: rand(0.25, 0.6), t: 0, color, size: rand(1.5, 3.2) });
  },

  burst(x, y, color, n, speed) {
    for (let i = 0; i < n; i++) this.spark(x, y, color, speed);
    if (this.particles.length < 700) {
      for (let i = 0; i < Math.min(6, n / 3); i++) {
        const a = rand(0, Math.PI * 2);
        const v = rand(60, speed * 0.7);
        this.particles.push({
          x, y, vx: Math.cos(a) * v, vy: Math.sin(a) * v, life: rand(0.5, 0.9), t: 0, color,
          size: rand(4, 8), shard: true, rot: rand(0, 6), spin: rand(-10, 10),
        });
      }
    }
  },

  floater(x, y, str, color, size = 20) {
    this.floaters.push({ x, y, str, color, size, t: 0, life: 0.9 });
  },

  // ---------------------------------------------------------------------------
  // 撃破・被弾
  // ---------------------------------------------------------------------------
  killEnemy(e) {
    const def = ENEMY_TYPES[e.type];
    this.combo++;
    this.comboT = 1.4;
    this.maxCombo = Math.max(this.maxCombo, this.combo);
    this.kills++;
    const mult = this.multiplier();
    const pts = Math.round(def.score * mult);
    this.score += pts;
    this.floater(e.x, e.y - 10, `${pts}`, mult > 1 ? COLORS.yellow : COLORS.white, mult > 2 ? 22 : 17);
    this.burst(e.x, e.y, def.color, e.type === 'tank' ? 40 : 18, e.type === 'tank' ? 380 : 260);
    this.rings.push({ x: e.x, y: e.y, r: e.r, max: e.r * 3.2, life: 0.3, t: 0, color: def.color, width: 3 });
    Sound.kill(e.type === 'tank');
    if (e.type === 'tank') {
      this.shake = Math.min(1, this.shake + 0.4);
      this.hitStop = 0.05;
      for (let i = 0; i < 3; i++) this.spawn({ type: 'drone', x: e.x + (i - 1) * 30 });
      for (const d of this.enemies.slice(-3)) d.y = e.y;
    }
    if (e.type === 'orb') {
      this.bombs = Math.min(5, this.bombs + 1);
      this.floater(e.x, e.y + 22, 'NOVA +1', COLORS.magenta, 20);
      Sound.level(true);
    }
    if (this.kills % 60 === 0) {
      this.bombs = Math.min(5, this.bombs + 1);
      this.floater(VW / 2, TURRET_Y - 140, 'NOVA +1', COLORS.magenta, 24);
    }
  },

  multiplier() {
    return (1 + Math.min(3, Math.floor(this.combo / 10) * 0.5)) * (this.level === 2 ? 2 : 1);
  },

  hurt(amount, x) {
    this.shield -= amount;
    this.shake = 1;
    this.dangerFlash = 0.6;
    this.combo = 0;
    Sound.damage();
    this.burst(x, DANGER_Y, COLORS.red, 30, 300);
    AKey.led('blink', COLORS.red, 120);
    this.ledHoldT = 0.6;
    if (this.shield <= 0) this.gameOver();
  },

  gameOver() {
    this.shield = 0;
    this.newRecord = this.score > this.best;
    if (this.newRecord) {
      this.best = this.score;
      localStorage.setItem('blaster.best', String(this.best));
    }
    this.burst(VW / 2, TURRET_Y, COLORS.cyan, 80, 500);
    Sound.kill(true);
    this.setState('over');
    AKey.led(this.newRecord ? 'blink' : 'breathe', this.newRecord ? COLORS.yellow : COLORS.red, this.newRecord ? 300 : 1800);
    AKey.display({
      icon: this.newRecord ? 'star' : 'cross',
      text: `${this.score}`,
      fg: this.newRecord ? COLORS.yellow : COLORS.red,
    });
  },

  // ---------------------------------------------------------------------------
  // 更新
  // ---------------------------------------------------------------------------
  update(dt) {
    this.t += dt;
    this.stateT += dt;
    this.flash = Math.max(0, this.flash - dt * 2.5);
    this.dangerFlash = Math.max(0, this.dangerFlash - dt);
    this.shake = Math.max(0, this.shake - dt * 2.2);
    this.updateEffects(dt);

    if (this.state === 'title') {
      if (!this.titleManual) {
        this.titleTimer += dt;
        if (this.titleTimer > 1.5) {
          this.titleTimer = 0;
          this.titleChoice = 1 - this.titleChoice;
          Sound.tick();
        }
      }
      return;
    }
    if (this.state === 'mash') return this.updateMash(dt);
    if (this.state !== 'play') return;

    if (this.hitStop > 0) {
      this.hitStop -= dt;
      return;
    }

    const now = performance.now();
    const cps = Input.cps(now);

    // 連打の強さ（下がるときは少し粘る）
    const target = cps >= FEVER_CPS ? 2 : cps >= RAPID_CPS ? 1 : 0;
    if (target >= this.level) {
      if (target > this.level) {
        this.floater(VW / 2, TURRET_Y - 90, target === 2 ? 'FEVER!!' : 'RAPID!', target === 2 ? COLORS.magenta : COLORS.orange, target === 2 ? 40 : 30);
        Sound.level(true);
        if (target === 2) this.flash = 0.5;
      }
      this.level = target;
      this.feverHold = 0.7;
    } else {
      this.feverHold -= dt;
      if (this.feverHold <= 0) {
        this.level = Math.max(target, this.level - 1);
        this.feverHold = 0.5;
      }
    }

    // 狙い（左右に振れる。ウェーブが進むと少し速く）
    this.aimPhase += dt * (1.9 + Math.min(this.wave, 12) * 0.05);
    this.aim = Math.sin(this.aimPhase) * 1.05;
    this.recoil = Math.max(0, this.recoil - dt * 10);

    // 長押しで NOVA を溜める
    if (Input.held && this.bombs > 0) {
      const held = (now - Input.pressedAt) / 1000;
      if (held > CHARGE_START) {
        const before = this.charge;
        this.charge = clamp((held - CHARGE_START) / (CHARGE_FULL - CHARGE_START), 0, 1);
        this.chargeTick -= dt;
        if (this.chargeTick <= 0 && this.charge < 1) {
          Sound.charge(this.charge);
          this.chargeTick = 0.08;
        }
        if (before < 1 && this.charge >= 1) Sound.level(true);
      }
    } else if (!Input.held) {
      this.charge = 0;
    }

    // コンボの時間切れ
    if (this.combo > 0) {
      this.comboT -= dt;
      if (this.comboT <= 0) this.combo = 0;
    }

    // 出現
    this.waveT += dt;
    while (this.spawnQueue.length && this.spawnQueue[0].at <= this.waveT) this.spawn(this.spawnQueue.shift());
    if (!this.spawnQueue.length) this.waveSpawned = true;

    this.updateBullets(dt);
    this.updateEnemies(dt);
    this.updateBoss(dt);

    if (this.state === 'play' && this.waveSpawned && !this.enemies.some((e) => e.type !== 'orb') && !this.boss) {
      // ウェーブ突破のボーナス
      const bonus = 1000 * this.wave + this.shield * 200;
      this.score += bonus;
      this.floater(VW / 2, VH / 2 + 40, `CLEAR  +${bonus}`, COLORS.green, 28);
      Sound.clear();
      if (this.shield < MAX_SHIELD && this.wave % 3 === 0) {
        this.shield++;
        this.floater(VW / 2, VH / 2 + 80, 'SHIELD +1', COLORS.cyan, 22);
      }
      this.enemies = this.enemies.filter((e) => e.type !== 'orb');
      this.nextWave();
    }

    this.shownScore = lerp(this.shownScore, this.score, Math.min(1, dt * 10));
    if (this.score - this.shownScore < 1) this.shownScore = this.score;
    this.updateDevice(dt, cps);
  },

  updateEffects(dt) {
    for (const p of this.particles) {
      p.t += dt;
      p.x += p.vx * dt;
      p.y += p.vy * dt;
      p.vx *= 1 - dt * 2.2;
      p.vy *= 1 - dt * 2.2;
      if (p.shard) p.rot += p.spin * dt;
    }
    this.particles = this.particles.filter((p) => p.t < p.life);
    for (const f of this.floaters) {
      f.t += dt;
      f.y -= dt * 50;
    }
    this.floaters = this.floaters.filter((f) => f.t < f.life);
    for (const r of this.rings) r.t += dt;
    this.rings = this.rings.filter((r) => r.t < r.life);
    if (this.banner) {
      this.banner.t += dt;
      if (this.banner.t > 2.2) this.banner = null;
    }
  },

  updateBullets(dt) {
    for (const b of this.bullets) {
      b.x += b.vx * dt;
      b.y += b.vy * dt;
    }
    this.bullets = this.bullets.filter((b) => b.y > -40 && b.x > -40 && b.x < VW + 40 && !b.dead);
  },

  updateEnemies(dt) {
    for (const e of this.enemies) {
      e.t += dt;
      e.rot += e.spin * dt;
      e.flash = Math.max(0, e.flash - dt * 8);
      if (e.type === 'zig') e.x = clamp(e.baseX + Math.sin(e.t * 2.6) * 70, 20, VW - 20);
      if (e.type === 'orb') e.x += e.vx * dt;
      e.y += e.vy * dt;
    }

    // 弾との当たり
    for (const b of this.bullets) {
      if (b.dead) continue;
      for (const e of this.enemies) {
        if (e.dead || b.hit.has(e)) continue;
        const dx = b.x - e.x;
        const dy = b.y - e.y;
        const hr = e.r + b.r + 5; // 少し甘めに当てる
        if (dx * dx + dy * dy > hr * hr) continue;
        b.hit.add(e);
        e.hp -= b.dmg;
        e.flash = 1;
        this.spark(b.x, b.y, b.color, 180);
        if (e.hp <= 0) {
          e.dead = true;
          this.killEnemy(e);
        } else {
          Sound.hit();
        }
        if (b.pierce > 0) b.pierce--;
        else {
          b.dead = true;
          break;
        }
      }
    }

    // NOVA の衝撃波
    for (const r of this.rings) {
      if (!r.nova) continue;
      const rad = lerp(r.r, r.max, r.t / r.life);
      for (const e of this.enemies) {
        if (e.dead) continue;
        if (Math.hypot(e.x - r.x, e.y - r.y) < rad) {
          e.dead = true;
          this.killEnemy(e);
        }
      }
      if (this.boss && !r.bossHit && Math.hypot(this.boss.x - r.x, this.boss.y - r.y) < rad) {
        r.bossHit = true;
        this.damageBoss(Math.max(30, this.boss.maxHp * 0.18), this.boss.x, this.boss.y + 40);
      }
    }

    // 防衛線を越えた敵
    for (const e of this.enemies) {
      if (e.dead) continue;
      if (e.type === 'orb' && (e.x < -60 || e.x > VW + 60)) e.dead = true;
      if (e.y > DANGER_Y && e.type !== 'orb') {
        e.dead = true;
        this.hurt(ENEMY_TYPES[e.type].damage, e.x);
        if (this.state !== 'play') return;
      }
    }
    this.enemies = this.enemies.filter((e) => !e.dead);
  },

  updateBoss(dt) {
    const b = this.boss;
    if (!b) return;
    b.t += dt;
    b.rot += dt * (0.6 + (1 - b.hp / b.maxHp) * 1.6);
    b.flash = Math.max(0, b.flash - dt * 8);
    // 降りてきてから左右に動き、少しずつ迫ってくる
    const enter = Math.min(1, b.t / 2.5);
    b.x = VW / 2 + Math.sin(b.t * 0.7) * 170 * enter;
    b.y = lerp(-120, 200, enter) + Math.max(0, b.t - 2.5) * (5 + b.n * 1.5);
    b.spawnT -= dt;
    if (b.spawnT <= 0 && b.t > 2.5) {
      b.spawnT = Math.max(1.1, 2.6 - b.n * 0.3);
      const type = Math.random() < 0.3 ? 'dart' : 'drone';
      this.spawn({ type, x: b.x + rand(-40, 40) });
      const e = this.enemies[this.enemies.length - 1];
      e.y = b.y + 40;
    }
    for (const bl of this.bullets) {
      if (bl.dead) continue;
      if (Math.hypot(bl.x - b.x, bl.y - b.y) < b.r + bl.r) {
        bl.dead = true;
        this.spark(bl.x, bl.y, bl.color, 220);
        this.damageBoss(bl.dmg, bl.x, bl.y);
        if (!this.boss) return;
      }
    }
    if (b.y > DANGER_Y - b.r) {
      this.boss = null;
      this.hurt(MAX_SHIELD, VW / 2);
    }
  },

  damageBoss(dmg, x, y) {
    const b = this.boss;
    b.hp -= dmg;
    b.flash = 1;
    Sound.hit();
    if (b.hp > 0) return;
    const pts = Math.round((8000 + b.n * 4000) * (this.level === 2 ? 2 : 1));
    this.score += pts;
    this.kills++;
    this.floater(b.x, b.y, `BOSS DOWN  +${pts}`, COLORS.yellow, 30);
    for (let i = 0; i < 5; i++) {
      setTimeout(() => {
        this.burst(b.x + rand(-60, 60), b.y + rand(-60, 60), i % 2 ? b.color : COLORS.yellow, 50, 480);
        this.rings.push({ x: b.x, y: b.y, r: 30, max: 260 + i * 60, life: 0.6, t: 0, color: b.color, width: 6 });
        Sound.kill(true);
      }, i * 140);
    }
    this.flash = 1;
    this.shake = 1;
    this.hitStop = 0.12;
    this.boss = null;
    this.bombs = Math.min(5, this.bombs + 1);
    if (this.shield < MAX_SHIELD) this.shield++;
    AKey.led('blink', COLORS.yellow, 150);
    this.ledHoldT = 1.5;
  },

  updateMash(dt) {
    const T = this.stateT;
    if (T < 3) {
      const n = 3 - Math.floor(T);
      if (n !== this.mashCountdown) {
        this.mashCountdown = n;
        Sound.tick();
        AKey.display({ text: String(n), fg: COLORS.yellow, size: 3 });
      }
      return;
    }
    if (this.mashCountdown !== 0) {
      this.mashCountdown = 0;
      Sound.go();
      AKey.led('solid', COLORS.green);
    }
    const cps = Input.cps(performance.now());
    if (T < 13) {
      this.deviceUpdateT -= dt;
      if (this.deviceUpdateT <= 0) {
        this.deviceUpdateT = 0.35;
        AKey.display({ text: String(this.mashCount), fg: hsl(this.mashCount * 7), size: 3 });
        AKey.led(cps >= FEVER_CPS ? 'blink' : 'solid', cps >= FEVER_CPS ? COLORS.magenta : cps >= RAPID_CPS ? COLORS.orange : COLORS.green, 150);
      }
      return;
    }
    // 終了
    const best = Math.max(...this.mashPerSec.map((v) => v || 0), 0);
    this.mashBestSec = best;
    this.newRecord = this.mashCount > this.bestMash;
    if (this.newRecord) {
      this.bestMash = this.mashCount;
      localStorage.setItem('blaster.bestMash', String(this.bestMash));
    }
    Sound.clear();
    this.setState('mashOver');
    AKey.led(this.newRecord ? 'blink' : 'breathe', this.newRecord ? COLORS.yellow : COLORS.cyan, this.newRecord ? 300 : 1800);
    AKey.display({ icon: this.newRecord ? 'star' : 'check', text: `${this.mashCount} 回`, fg: this.newRecord ? COLORS.yellow : COLORS.cyan });
  },

  /** AKey の LED と画面にゲームの様子を出す（変わったときだけ・画面は間引く） */
  updateDevice(dt, cps) {
    if (this.ledHoldT > 0) {
      this.ledHoldT -= dt;
    } else if (this.boss) {
      AKey.led('breathe', COLORS.red, 900);
    } else {
      const [mode, color, period] = this.level === 2 ? ['blink', COLORS.magenta, 160]
        : this.level === 1 ? ['solid', COLORS.orange, 1000] : ['solid', COLORS.green, 1000];
      AKey.led(mode, color, period);
    }
    this.deviceUpdateT -= dt;
    if (this.deviceUpdateT <= 0) {
      this.deviceUpdateT = 0.6;
      const label = this.boss ? `BOSS ${Math.ceil((this.boss.hp / this.boss.maxHp) * 100)}%` : `WAVE ${this.wave}`;
      AKey.display({
        text: `${this.score}\n${label}${this.level === 2 ? '\nFEVER' : ''}`,
        fg: this.level === 2 ? COLORS.magenta : this.level === 1 ? COLORS.orange : COLORS.cyan,
      });
    }
  },

  // ---------------------------------------------------------------------------
  // 描画
  // ---------------------------------------------------------------------------
  draw() {
    const shake = this.shake * this.shake * 14;
    ctx.save();
    ctx.setTransform(dpr * scale, 0, 0, dpr * scale, dpr * (offX + rand(-shake, shake)), dpr * (offY + rand(-shake, shake)));

    // 画面の枠
    ctx.strokeStyle = 'rgba(56, 232, 255, 0.18)';
    ctx.lineWidth = 2;
    ctx.strokeRect(1, 1, VW - 2, VH - 2);

    if (this.state === 'title') this.drawTitle();
    else if (this.state === 'mash' || this.state === 'mashOver') this.drawMash();
    else this.drawPlay();

    this.drawEffects();

    if (this.flash > 0) {
      ctx.fillStyle = `rgba(255,255,255,${this.flash * 0.35})`;
      ctx.fillRect(0, 0, VW, VH);
    }
    if (this.dangerFlash > 0) {
      ctx.fillStyle = `rgba(255,40,80,${this.dangerFlash * 0.35})`;
      ctx.fillRect(0, 0, VW, VH);
    }
    ctx.restore();
  },

  drawStatusLine(y) {
    const name = AKey.deviceName;
    const [dot, msg] = !AKey.bridge ? [COLORS.white, 'スペースキー・クリックで遊べます']
      : !AKey.status.app ? [COLORS.orange, 'AKey アプリを起動すると AKey で遊べます']
        : name ? [COLORS.green, `${name} で遊べます`] : [COLORS.orange, 'AKey が接続されていません'];
    ctx.font = '600 14px -apple-system, "Hiragino Sans", sans-serif';
    const w = ctx.measureText(msg).width;
    glow(dot, 10);
    ctx.fillStyle = dot;
    ctx.beginPath();
    ctx.arc(VW / 2 - w / 2 - 12, y, 4, 0, Math.PI * 2);
    ctx.fill();
    ctx.shadowBlur = 0;
    text(msg, VW / 2 + 6, y, 14, 'rgba(232,236,255,0.75)', 'center', 600, 0);
  },

  drawTitle() {
    const t = this.t;
    // ロゴ
    const pulse = 1 + Math.sin(t * 3) * 0.02;
    ctx.save();
    ctx.translate(VW / 2, 210);
    ctx.scale(pulse, pulse);
    text('AKEY', 0, -46, 64, COLORS.cyan, 'center', 900, 30);
    text('BLASTER', 0, 26, 74, COLORS.magenta, 'center', 900, 34);
    ctx.restore();
    text('ワンキー連打シューティング', VW / 2, 300, 18, 'rgba(232,236,255,0.8)', 'center', 700, 0);

    // 砲台の飾り
    this.drawTurret(VW / 2, 420, Math.sin(t * 1.8) * 0.9, 0, 0);

    // モードの選択（自動で切り替わるので、選びたいときに押す）
    const cards = [
      { title: 'シューティング', sub: '押して撃つ・連打で FEVER\n長押しで NOVA', color: COLORS.cyan, best: this.best ? `BEST ${this.best}` : '' },
      { title: '10 秒連打', sub: '10 秒で何回押せるか\n挑戦しよう', color: COLORS.yellow, best: this.bestMash ? `BEST ${this.bestMash} 回` : '' },
    ];
    cards.forEach((c, i) => {
      const x = 60 + i * 250;
      const y = 520;
      const sel = this.titleChoice === i;
      ctx.save();
      ctx.globalAlpha = sel ? 1 : 0.45;
      glow(c.color, sel ? 26 : 0);
      ctx.strokeStyle = c.color;
      ctx.lineWidth = sel ? 3 : 1.5;
      ctx.fillStyle = sel ? 'rgba(20,24,60,0.85)' : 'rgba(12,14,30,0.6)';
      ctx.beginPath();
      ctx.roundRect(x, y, 230, 170, 18);
      ctx.fill();
      ctx.stroke();
      ctx.shadowBlur = 0;
      text(c.title, x + 115, y + 42, 26, c.color, 'center', 900, sel ? 16 : 0);
      c.sub.split('\n').forEach((line, k) => text(line, x + 115, y + 86 + k * 22, 14, 'rgba(232,236,255,0.8)', 'center', 600, 0));
      if (c.best) text(c.best, x + 115, y + 145, 14, COLORS.yellow, 'center', 800, 0);
      if (sel && !this.titleManual) {
        ctx.fillStyle = c.color;
        ctx.fillRect(x + 20, y + 162, (190 * this.titleTimer) / 1.5, 3);
      }
      ctx.restore();
    });

    const blink = Math.sin(t * 6) > -0.2;
    if (blink) text('選びたいほうが光っているときに キーを押す', VW / 2, 735, 17, COLORS.white, 'center', 800, 10);
    this.drawStatusLine(790);
    if (!Sound.ready) text('🔇 画面をクリックすると音が出ます', VW / 2, 830, 13, 'rgba(232,236,255,0.5)', 'center', 600, 0);
  },

  drawTurret(x, y, aim, recoil, level) {
    const color = level === 2 ? hsl(this.t * 400) : level === 1 ? COLORS.orange : COLORS.cyan;
    // 狙いの線
    ctx.save();
    ctx.translate(x, y);
    ctx.rotate(aim);
    const grad = ctx.createLinearGradient(0, 0, 0, -520);
    grad.addColorStop(0, color);
    grad.addColorStop(1, 'rgba(0,0,0,0)');
    ctx.strokeStyle = grad;
    ctx.globalAlpha = 0.35;
    ctx.setLineDash([6, 10]);
    ctx.lineDashOffset = -this.t * 60;
    ctx.lineWidth = 2;
    ctx.beginPath();
    ctx.moveTo(0, -40);
    ctx.lineTo(0, -520);
    ctx.stroke();
    ctx.setLineDash([]);
    ctx.globalAlpha = 1;
    // 砲身
    glow(color, 20);
    ctx.fillStyle = color;
    const back = recoil * 7;
    ctx.beginPath();
    ctx.roundRect(-7, -44 + back, 14, 34, 4);
    ctx.fill();
    ctx.restore();
    // 台座
    ctx.save();
    glow(color, 26);
    ctx.fillStyle = '#0b1028';
    ctx.strokeStyle = color;
    ctx.lineWidth = 3;
    poly(x, y, 30, 6, this.t * 0.6);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = color;
    poly(x, y, 10, 6, -this.t * 1.2);
    ctx.fill();
    ctx.restore();
  },

  drawPlay() {
    // 防衛線
    ctx.save();
    const danger = this.enemies.some((e) => e.y > DANGER_Y - 140 && e.type !== 'orb') || (this.boss && this.boss.y > DANGER_Y - 260);
    ctx.strokeStyle = danger ? `rgba(255,77,109,${0.5 + Math.sin(this.t * 14) * 0.3})` : 'rgba(56,232,255,0.25)';
    ctx.setLineDash([12, 10]);
    ctx.lineWidth = 2;
    ctx.beginPath();
    ctx.moveTo(0, DANGER_Y);
    ctx.lineTo(VW, DANGER_Y);
    ctx.stroke();
    ctx.restore();

    // 敵
    for (const e of this.enemies) this.drawEnemy(e);
    if (this.boss) this.drawBoss(this.boss);

    // 弾
    ctx.save();
    for (const b of this.bullets) {
      glow(b.color, 16);
      ctx.strokeStyle = b.color;
      ctx.lineWidth = b.r * 1.4;
      ctx.lineCap = 'round';
      ctx.beginPath();
      ctx.moveTo(b.x, b.y);
      ctx.lineTo(b.x - b.vx * 0.022, b.y - b.vy * 0.022);
      ctx.stroke();
    }
    ctx.restore();

    if (this.state === 'play' || this.stateT < 0.2) this.drawTurret(VW / 2, TURRET_Y, this.aim, this.recoil, this.level);

    // 溜め
    if (this.charge > 0 && this.state === 'play') {
      ctx.save();
      const full = this.charge >= 1;
      const c = full ? (Math.sin(this.t * 30) > 0 ? COLORS.magenta : COLORS.white) : COLORS.magenta;
      glow(COLORS.magenta, 24);
      ctx.strokeStyle = c;
      ctx.lineWidth = 5;
      ctx.beginPath();
      ctx.arc(VW / 2, TURRET_Y, 48, -Math.PI / 2, -Math.PI / 2 + Math.PI * 2 * this.charge);
      ctx.stroke();
      ctx.restore();
      text(full ? '離して NOVA!' : 'チャージ中…', VW / 2, TURRET_Y + 62, 15, COLORS.magenta, 'center', 800, 10);
    }

    this.drawHud();

    if (this.banner) {
      const b = this.banner;
      const a = b.t < 0.3 ? b.t / 0.3 : b.t > 1.8 ? (2.2 - b.t) / 0.4 : 1;
      ctx.save();
      ctx.globalAlpha = clamp(a, 0, 1);
      text(b.text, VW / 2, VH / 2 - 60, 56, b.color, 'center', 900, 30);
      if (b.sub) text(b.sub, VW / 2, VH / 2, 22, COLORS.white, 'center', 800, 12);
      ctx.restore();
    }

    if (this.state === 'over') this.drawResult();
  },

  drawEnemy(e) {
    const def = ENEMY_TYPES[e.type];
    ctx.save();
    const color = e.flash > 0 ? COLORS.white : def.color;
    glow(def.color, 18);
    ctx.strokeStyle = color;
    ctx.lineWidth = 3;
    ctx.fillStyle = 'rgba(8,10,25,0.85)';
    if (e.type === 'orb') {
      const r = e.r + Math.sin(e.t * 8) * 2;
      poly(e.x, e.y, r, 8, e.rot);
      ctx.fill();
      ctx.stroke();
      text('N', e.x, e.y + 1, 16, COLORS.magenta, 'center', 900, 8);
    } else {
      // 下向きの三角（進む向き）にする
      const rot = e.type === 'drone' || e.type === 'dart' ? Math.PI / 2 : e.rot;
      poly(e.x, e.y, e.r, def.sides, rot);
      ctx.fill();
      ctx.stroke();
      if (e.type === 'tank') {
        poly(e.x, e.y, e.r * 0.5, 6, -e.rot * 1.5);
        ctx.stroke();
      }
      if (e.maxHp > 1 && e.hp < e.maxHp) {
        ctx.shadowBlur = 0;
        ctx.fillStyle = 'rgba(255,255,255,0.2)';
        ctx.fillRect(e.x - e.r, e.y - e.r - 9, e.r * 2, 3);
        ctx.fillStyle = def.color;
        ctx.fillRect(e.x - e.r, e.y - e.r - 9, e.r * 2 * (e.hp / e.maxHp), 3);
      }
    }
    ctx.restore();
  },

  drawBoss(b) {
    ctx.save();
    const color = b.flash > 0 ? COLORS.white : b.color;
    glow(b.color, 40);
    ctx.lineWidth = 4;
    ctx.strokeStyle = color;
    ctx.fillStyle = 'rgba(15,8,35,0.9)';
    poly(b.x, b.y, b.r, 8, b.rot);
    ctx.fill();
    ctx.stroke();
    ctx.lineWidth = 3;
    poly(b.x, b.y, b.r * 0.62, 4, -b.rot * 1.7);
    ctx.stroke();
    // 回る盾
    for (let i = 0; i < 6; i++) {
      const a = b.rot * 1.4 + (i / 6) * Math.PI * 2;
      ctx.beginPath();
      ctx.arc(b.x + Math.cos(a) * (b.r + 20), b.y + Math.sin(a) * (b.r + 20), 6, 0, Math.PI * 2);
      ctx.fillStyle = color;
      ctx.fill();
    }
    // 目
    ctx.fillStyle = COLORS.red;
    glow(COLORS.red, 30);
    ctx.beginPath();
    ctx.arc(b.x, b.y, 12 + Math.sin(this.t * 8) * 3, 0, Math.PI * 2);
    ctx.fill();
    ctx.restore();
    // 体力
    const w = 420;
    ctx.save();
    ctx.fillStyle = 'rgba(255,255,255,0.12)';
    ctx.fillRect(VW / 2 - w / 2, 96, w, 10);
    glow(b.color, 14);
    ctx.fillStyle = b.color;
    ctx.fillRect(VW / 2 - w / 2, 96, (w * Math.max(0, b.hp)) / b.maxHp, 10);
    ctx.restore();
    text('BOSS — 連打で押し返せ！', VW / 2, 82, 14, b.color, 'center', 800, 8);
  },

  drawHud() {
    // スコア
    text(String(Math.round(this.shownScore)).padStart(7, '0'), 24, 34, 30, COLORS.white, 'left', 900, 10);
    text(`HI ${Math.max(this.best, this.score)}`, 26, 62, 13, 'rgba(232,236,255,0.6)', 'left', 700, 0);
    text(`WAVE ${this.wave}`, VW - 24, 34, 22, COLORS.cyan, 'right', 900, 10);

    // シールド
    for (let i = 0; i < MAX_SHIELD; i++) {
      const x = VW - 24 - (MAX_SHIELD - 1 - i) * 22;
      ctx.save();
      const on = i < this.shield;
      glow(COLORS.cyan, on ? 10 : 0);
      ctx.fillStyle = on ? COLORS.cyan : 'rgba(255,255,255,0.12)';
      poly(x - 6, 64, 8, 6, Math.PI / 6);
      ctx.fill();
      ctx.restore();
    }

    // NOVA の残り
    for (let i = 0; i < this.bombs; i++) {
      ctx.save();
      glow(COLORS.magenta, 10);
      ctx.strokeStyle = COLORS.magenta;
      ctx.lineWidth = 2;
      ctx.beginPath();
      ctx.arc(VW - 30 - i * 20, VH - 28, 6, 0, Math.PI * 2);
      ctx.stroke();
      ctx.restore();
    }
    text('NOVA', VW - 30 - this.bombs * 20 - 4, VH - 28, 12, COLORS.magenta, 'right', 800, 0);
    // 序盤は NOVA の使い方を出しておく
    if (this.wave <= 2 && this.bombs > 0 && this.charge === 0) {
      ctx.save();
      ctx.globalAlpha = 0.55 + Math.sin(this.t * 4) * 0.25;
      text('長押しして離す', VW - 30, VH - 50, 12, COLORS.magenta, 'right', 700, 0);
      ctx.restore();
    }
    if (Sound.muted) text('🔇', VW / 2, 34, 16, COLORS.white, 'center', 400, 0);

    // 連打メーター
    const cps = Input.cps(performance.now());
    const mx = 24;
    const my = VH - 40;
    const mw = 200;
    ctx.save();
    ctx.fillStyle = 'rgba(255,255,255,0.1)';
    ctx.fillRect(mx, my, mw, 10);
    const ratio = clamp(cps / 12, 0, 1);
    const color = this.level === 2 ? hsl(this.t * 400) : this.level === 1 ? COLORS.orange : COLORS.cyan;
    glow(color, 14);
    ctx.fillStyle = color;
    ctx.fillRect(mx, my, mw * ratio, 10);
    ctx.shadowBlur = 0;
    ctx.fillStyle = 'rgba(255,255,255,0.5)';
    ctx.fillRect(mx + (mw * RAPID_CPS) / 12, my - 3, 2, 16);
    ctx.fillRect(mx + (mw * FEVER_CPS) / 12, my - 3, 2, 16);
    ctx.restore();
    const label = this.level === 2 ? 'FEVER ×2' : this.level === 1 ? 'RAPID' : '連打で強化';
    text(`${cps} 連/秒`, mx, my - 16, 14, color, 'left', 800, 6);
    text(label, mx + mw, my - 16, 14, color, 'right', 900, 6);

    // コンボ
    if (this.combo >= 3) {
      const s = 1 + Math.max(0, this.comboT - 1.2) * 2;
      ctx.save();
      ctx.translate(VW - 24, 120);
      ctx.scale(s, s);
      text(`${this.combo} COMBO`, 0, 0, 24, COLORS.yellow, 'right', 900, 14);
      ctx.restore();
      const mult = this.multiplier();
      if (mult > 1) text(`×${mult}`, VW - 24, 148, 16, COLORS.yellow, 'right', 800, 6);
    }
  },

  drawResult() {
    const a = clamp(this.stateT / 0.5, 0, 1);
    ctx.save();
    ctx.globalAlpha = a;
    ctx.fillStyle = 'rgba(3,4,12,0.72)';
    ctx.fillRect(0, 0, VW, VH);
    text('GAME OVER', VW / 2, 220, 60, COLORS.red, 'center', 900, 30);
    text(String(this.score), VW / 2, 330, 72, COLORS.white, 'center', 900, 20);
    if (this.newRecord) text('★ NEW RECORD ★', VW / 2, 395, 26, COLORS.yellow, 'center', 900, 20);
    const rows = [
      ['到達ウェーブ', `${this.wave}`],
      ['撃破数', `${this.kills}`],
      ['最大コンボ', `${this.maxCombo}`],
      ['最高連打', `${this.maxCps} 回/秒`],
    ];
    rows.forEach(([k, v], i) => {
      text(k, VW / 2 - 140, 470 + i * 44, 18, 'rgba(232,236,255,0.7)', 'left', 700, 0);
      text(v, VW / 2 + 140, 470 + i * 44, 22, COLORS.cyan, 'right', 900, 8);
    });
    if (this.stateT > 1.6 && Math.sin(this.t * 6) > -0.2) text('キーを押してタイトルへ', VW / 2, 700, 20, COLORS.white, 'center', 800, 10);
    ctx.restore();
  },

  drawMash() {
    const T = this.stateT;
    text('10 秒連打チャレンジ', VW / 2, 90, 26, COLORS.yellow, 'center', 900, 14);
    if (this.state === 'mash' && T < 3) {
      const n = 3 - Math.floor(T);
      const f = T % 1;
      ctx.save();
      ctx.globalAlpha = 1 - f * 0.6;
      text(String(n), VW / 2, VH / 2 - 40, 180 * (1 + f * 0.3), COLORS.yellow, 'center', 900, 40);
      ctx.restore();
      text('合図で連打！', VW / 2, VH / 2 + 110, 22, COLORS.white, 'center', 800, 8);
      return;
    }
    const playing = this.state === 'mash';
    const left = playing ? Math.max(0, 13 - T) : 0;
    const cps = Input.cps(performance.now());
    const hue = this.mashCount * 7;
    // 残り時間のリング
    ctx.save();
    ctx.lineWidth = 10;
    ctx.strokeStyle = 'rgba(255,255,255,0.08)';
    ctx.beginPath();
    ctx.arc(VW / 2, VH / 2 - 40, 190, 0, Math.PI * 2);
    ctx.stroke();
    glow(hsl(hue), 24);
    ctx.strokeStyle = hsl(hue);
    ctx.beginPath();
    ctx.arc(VW / 2, VH / 2 - 40, 190, -Math.PI / 2, -Math.PI / 2 + (Math.PI * 2 * left) / 10);
    ctx.stroke();
    ctx.restore();
    const pop = playing ? 1 + Math.max(0, 0.15 - (performance.now() - Input.pressedAt) / 1000) : 1;
    ctx.save();
    ctx.translate(VW / 2, VH / 2 - 50);
    ctx.scale(pop, pop);
    text(String(this.mashCount), 0, 0, 150, hsl(hue), 'center', 900, 40);
    ctx.restore();
    text(playing ? `${left.toFixed(1)} 秒` : '終了！', VW / 2, VH / 2 + 60, 26, COLORS.white, 'center', 800, 8);
    if (playing) text(`${cps} 回/秒`, VW / 2, VH / 2 + 100, 18, cps >= FEVER_CPS ? COLORS.magenta : COLORS.cyan, 'center', 800, 8);

    // 1 秒ごとの棒グラフ
    const gx = VW / 2 - 200;
    const gy = VH - 150;
    for (let i = 0; i < 10; i++) {
      const v = this.mashPerSec[i] || 0;
      const h = Math.min(120, v * 7);
      ctx.save();
      glow(hsl(i * 30 + 180), v ? 10 : 0);
      ctx.fillStyle = v ? hsl(i * 30 + 180) : 'rgba(255,255,255,0.08)';
      ctx.fillRect(gx + i * 40 + 6, gy - h, 28, h + 2);
      ctx.restore();
      if (v) text(String(v), gx + i * 40 + 20, gy - h - 12, 12, 'rgba(232,236,255,0.8)', 'center', 700, 0);
    }

    if (!playing) {
      ctx.save();
      ctx.globalAlpha = clamp(T / 0.4, 0, 1);
      const [rank, color] = mashRank(this.mashCount);
      text(rank, VW / 2, 190, 34, color, 'center', 900, 20);
      if (this.newRecord) text('★ NEW RECORD ★', VW / 2, 232, 20, COLORS.yellow, 'center', 900, 14);
      text(`最高 ${this.mashBestSec} 回/秒   ・   自己ベスト ${this.bestMash} 回`, VW / 2, VH - 100, 15, 'rgba(232,236,255,0.75)', 'center', 700, 0);
      if (T > 1.6 && Math.sin(this.t * 6) > -0.2) text('キーを押してタイトルへ', VW / 2, VH - 50, 18, COLORS.white, 'center', 800, 10);
      ctx.restore();
    }
  },

  drawEffects() {
    ctx.save();
    for (const r of this.rings) {
      const p = r.t / r.life;
      const rad = lerp(r.r, r.max, 1 - (1 - p) * (1 - p));
      ctx.globalAlpha = 1 - p;
      glow(r.color, 20);
      ctx.strokeStyle = r.color;
      ctx.lineWidth = (r.width || 4) * (1 - p) + 1;
      ctx.beginPath();
      ctx.arc(r.x, r.y, rad, 0, Math.PI * 2);
      ctx.stroke();
    }
    ctx.shadowBlur = 0;
    ctx.globalCompositeOperation = 'lighter';
    for (const p of this.particles) {
      const a = 1 - p.t / p.life;
      ctx.globalAlpha = a;
      ctx.fillStyle = p.color;
      if (p.shard) {
        ctx.save();
        ctx.translate(p.x, p.y);
        ctx.rotate(p.rot);
        ctx.fillRect(-p.size / 2, -p.size / 4, p.size, p.size / 2);
        ctx.restore();
      } else {
        ctx.fillRect(p.x - p.size / 2, p.y - p.size / 2, p.size, p.size);
      }
    }
    ctx.globalCompositeOperation = 'source-over';
    for (const f of this.floaters) {
      ctx.globalAlpha = 1 - f.t / f.life;
      text(f.str, f.x, f.y, f.size, f.color, 'center', 900, 10);
    }
    ctx.restore();
  },
};

function mashRank(n) {
  if (n >= 120) return ['ビームの化身', COLORS.magenta];
  if (n >= 100) return ['人間連射機', COLORS.magenta];
  if (n >= 80) return ['連打の達人', COLORS.orange];
  if (n >= 60) return ['なかなかの指', COLORS.yellow];
  if (n >= 40) return ['ウォームアップ完了', COLORS.green];
  return ['まだまだこれから', COLORS.cyan];
}

// ---------------------------------------------------------------------------
// ループ
// ---------------------------------------------------------------------------
let last = performance.now();
function step(now) {
  const dt = Math.min(0.05, (now - last) / 1000);
  last = now;
  Game.update(dt);
  const speed = Game.state === 'play' ? 160 + Game.level * 220 : Game.state === 'mash' ? 120 + Input.cps(now) * 40 : 60;
  drawStars(dt, speed);
  Game.draw();
}

function frame(now) {
  step(now);
  requestAnimationFrame(frame);
}

// 動作確認用: ?auto=<回/秒> で自動連打する（?mode=mash で 10 秒連打）。描画はタイマーで進める
const params = new URLSearchParams(location.search);
const auto = Number(params.get('auto') || 0);

AKey.connect();
Game.setState('title');
if (auto > 0) {
  if (params.get('mode') === 'mash') Game.titleChoice = 1;
  setInterval(() => {
    Input.press('auto');
    setTimeout(() => Input.release('auto'), 30);
  }, 1000 / auto);
  setInterval(() => step(performance.now()), 16);
  const paint = () => requestAnimationFrame(paint); // 合成を止めないため
  requestAnimationFrame(paint);
} else {
  requestAnimationFrame(frame);
}
window.Game = Game;
window.AKey = AKey;
