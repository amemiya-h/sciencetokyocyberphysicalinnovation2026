/*
  CPI-TT-005 — 2-DOF Bench-Mounted Offset Platter & Spinner Firmware
  Hardware: Arduino Uno + CNC Shield V3 + 2x DRV8825 (1/32 microstepping: install M0, M1, M2 jumpers!)
    - X slot (STEP D2, DIR D5): NEMA 17 #1 -> theta spinner (20T/60T 2GT belt, 3:1 -> 19,200 usteps/rev)
    - Z slot (STEP D4, DIR D7): NEMA 17 #2 -> r/phi offset arm (18T/72T spur gears, 4:1 -> 25,600 usteps/rev)
    - Supply: 12 V bench supply (~1.5 A limit). Set DRV8825 Vref <= 0.4-0.5 V for 34 mm short-body NEMA 17s!

  Serial 115200 baud, one command per line (backward-compatible with tt_firmware.ino):
    PLAY [mag] [minutes] [r_start] [r_end]
                              Constant Linear Velocity (CLV) whole-disk microscope spiral scan!
                              Auto-sizes radial pitch from Keyence VHX magnification (30% radial
                              overlap on 4:3 FOV_V = 229.5 / mag mm) and holds constant surface
                              speed v = L / (60*minutes) to minimize peak motion blur.
                              Defaults: mag=30 (30x), minutes=5.0, r=146 -> 58 mm.
                                PLAY          -> 30x, 5 min (p=5.36 mm/rev, v=35.1 mm/s)
                                PLAY 30       -> 30x, 5 min (same as PLAY; "30x" also accepted)
                                PLAY 50       -> 50x, 5 min (p=3.21 mm/rev, v=58.5 mm/s)
                                PLAY 50 8     -> 50x, 8 min (slower, v=36.6 mm/s, less blur)
                                PLAY 30 0.5   -> 30x, 30-sec quick full-sweep test
                              Raw CAV spiral: L <deg_s> <pitch_mm> [r_start] [r_end].
                              Stop anytime with S (ramped) or X (immediate).
    V <deg/s>                 continuous theta rotation (signed). V 0 = ramp down and stop
    M <deg>                   relative theta move
    A <deg>                   absolute theta move (from zero)
    I <step_deg> <dwell_ms> <count> [settle_ms]
                              index scan mode: move step, settle, dwell, repeat (settle default 300 ms)
    S                         stop (ramped)      X  stop now (no ramp)
    Z                         set current theta as zero
    P                         print theta position: POS,<t>,<steps>,<deg>
    R <deg/s>                 max theta speed    (default 20 deg/s)
    C <deg/s^2>               theta acceleration (default 40 deg/s^2)
    E <0|1>                   driver disable (0) / enable (1)

  Radial offset-arm axis (Y slot, non-linear polar kinematics O1=(0,-220), R_arm=166 mm, r in [54..153] mm):
    G <r_mm>                  absolute radial move to r in [54.0 .. 153.0] mm
    Y <dr_mm>                 relative radial move by dr_mm (computes exact delta-phi!)
    F <dphi_deg>              direct relative arm angle move in degrees (handy for calibration/homing)
    W <deg/s>                 arm angular speed  (default 6 deg/s)
    K [r_mm]                  calibrate current arm position as r_mm (default 54.0 mm -> phi = 90.0 deg)
                              Tip: align outer LP edge (150 mm) under lens and send "K 150", or inner stop "K 54"
    Q                         print radial state: RD,<t>,<phi_steps>,<r_mm>,<phi_deg>
*/

#include <Arduino.h>
#include <math.h>
#include <ctype.h>

// ---------------- hardware pins (CNC Shield V3) ----------------
const uint8_t PIN_STEP  = 2;    // X STEP (theta spinner)
const uint8_t PIN_DIR   = 5;    // X DIR
const uint8_t PIN_YSTEP = 4;    // Z STEP (r/phi offset arm — CNC Shield V3 Z slot!)
const uint8_t PIN_YDIR  = 7;    // Z DIR  (r/phi offset arm — CNC Shield V3 Z slot!)
const uint8_t PIN_EN    = 8;    // shared enable, active LOW

const bool THETA_DIR_INVERT = false;   // flip if +theta rotates opposite desired sense
const bool ARM_DIR_INVERT   = false;   // flip if +phi moves arm toward smaller r instead of larger r

// ---------------- CPI-TT-005 mechanics ----------------
const long  MOTOR_STEPS = 200;
const long  MICROSTEPS  = 32;          // DRV8825 with M0+M1+M2 jumpers installed

// X axis (theta spinner): 20T -> 60T 2GT belt (3:1)
const long  THETA_RATIO         = 3;
const long  STEPS_PER_REV       = MOTOR_STEPS * MICROSTEPS * THETA_RATIO;  // 19,200
const float STEPS_PER_DEG       = STEPS_PER_REV / 360.0f;                  // 53.3333

// Y axis (offset arm phi): 18T -> 72T involute spur gear (4:1)
const long  ARM_RATIO           = 4;
const long  ARM_STEPS_PER_REV   = MOTOR_STEPS * MICROSTEPS * ARM_RATIO;    // 25,600
const float ARM_STEPS_PER_DEG   = ARM_STEPS_PER_REV / 360.0f;              // 71.1111

// Exact offset-arm geometry (mm)
const float O1_DIST = 220.0f;          // |O1_Y| = 220.0 mm
const float R_ARM   = 166.0f;          // pivot O1 to spinner spindle S
const float R_MIN   = 54.0f;           // phi = 90.0 deg (inner groove safe limit)
const float R_MAX   = 153.0f;          // phi = 134.0 deg (past 12" LP tip)

// ---------------- kinematics helpers ----------------
float phiDegToR(float phiDeg) {
  float rad = phiDeg * (float)M_PI / 180.0f;
  float r2 = O1_DIST * O1_DIST + R_ARM * R_ARM - 2.0f * O1_DIST * R_ARM * sinf(rad);
  return r2 > 0.0f ? sqrtf(r2) : 0.0f;
}

float rToPhiDeg(float r) {
  if (r < R_MIN) r = R_MIN;
  if (r > R_MAX) r = R_MAX;
  float s = (O1_DIST * O1_DIST + R_ARM * R_ARM - r * r) / (2.0f * O1_DIST * R_ARM);
  if (s >  1.0f) s =  1.0f;
  if (s < -1.0f) s = -1.0f;
  // Left-swing branch: phi in [90, 180] deg
  return 180.0f - (asinf(s) * 180.0f / (float)M_PI);
}

long rToArmSteps(float r) {
  return lroundf((rToPhiDeg(r) - 90.0f) * ARM_STEPS_PER_DEG);
}

// ---------------- theta motion state (Timer1 ISR) ----------------
volatile long   pos = 0;
volatile long   remaining = 0;
volatile bool   continuous = false;
volatile int8_t dirSign = 1;
volatile bool   running = false;

float vmax  = 20.0f * STEPS_PER_DEG;
float accel = 40.0f * STEPS_PER_DEG;
float v = 0, vTarget = 0;
bool  stopping = false, moveActive = false;

// index mode
bool idxActive = false;
long idxStep = 0, idxCount = 0, idxDone = 0;
unsigned long idxSettle = 300, idxDwell = 500, idxT0 = 0;
enum IdxPhase { IDX_MOVE, IDX_SETTLE, IDX_DWELL } idxPhase = IDX_MOVE;

// arm (Z slot, D4/D7) state: armSteps = 0 corresponds to phi = 90.0 deg (r = 54.0 mm)
volatile long armSteps = 0;
float armSpeedDegPerSec = 6.0f;
float armAccelDegPerSec2 = 12.0f;      // gentle constant-acceleration ramp for 166 mm cantilever arm

// Hardware-timed Bresenham/DDS phase accumulator for butter-smooth Z stepping inside Timer1 ISR
volatile bool     armPlayEn        = false;
volatile uint32_t armPhase         = 0;
volatile uint32_t armPhaseInc      = 0; // 16.16 fixed-point Z steps per X step (65536 = 1:1)
volatile int8_t   armPlayDir       = -1;
volatile long     armPlayStopSteps = 0;

// Keyence VHX 4:3 short-axis FOV = 229.5 / mag mm (7.65 mm @ 30x, 4.59 mm @ 50x)
const float VHX_FOV_V_1X_MM   = 229.5f;
const float PLAY_OVERLAP_FRAC = 0.30f; // 30% radial overlap -> pitch = 0.70 * FOV_V

// continuous spiral PLAY state (rim -> center groove following / CLV microscope scan)
bool  playActive = false;
long  playStartPos = 0;
float playRStart = 146.0f;
float playREnd   = 58.0f;
float playPitch  = 5.0f;               // mm radial inward per platter revolution
float playCLV    = 0.0f;               // >0: constant linear surface speed (mm/s), 0: fixed deg/s
unsigned long playLastUpdateMs = 0;
unsigned long playLastReportMs = 0;

long readArmSteps() { long a; noInterrupts(); a = armSteps; interrupts(); return a; }
float currentPhiDeg() { return 90.0f + (readArmSteps() / ARM_STEPS_PER_DEG); }
float currentRmm()    { return phiDegToR(currentPhiDeg()); }

// ---------------- Timer1 stepper ISR ----------------
uint8_t  lastTimerCS  = 0;
uint16_t lastTimerOCR = 0;

void timerSetRate(float rate) {
  if (rate < 1.0f) { TIMSK1 &= ~_BV(OCIE1A); running = false; return; }
  uint8_t cs; float tick;
  if (rate >= 40.0f) { cs = _BV(CS11); tick = 2000000.0f; }
  else               { cs = _BV(CS11) | _BV(CS10); tick = 250000.0f; }
  unsigned long ocr = (unsigned long)(tick / rate) - 1;
  if (ocr > 65535UL) ocr = 65535UL;
  if (ocr < 99) ocr = 99;              // <= 20,000 steps/s (~375 deg/s = 62.5 RPM)
  if (running && cs == lastTimerCS && (uint16_t)ocr == lastTimerOCR) return;
  lastTimerCS  = cs;
  lastTimerOCR = (uint16_t)ocr;
  noInterrupts();
  TCCR1B = _BV(WGM12) | cs;
  OCR1A = (uint16_t)ocr;
  if (TCNT1 > OCR1A) TCNT1 = 0;
  TIMSK1 |= _BV(OCIE1A);
  running = true;
  interrupts();
}

ISR(TIMER1_COMPA_vect) {
  if (!continuous && remaining <= 0) { TIMSK1 &= ~_BV(OCIE1A); running = false; return; }
  // Pulse X (PD2) and, when DDS accumulator overflows, pulse Z (PD4) in exact hardware lockstep
  bool doArm = false;
  if (armPlayEn) {
    armPhase += armPhaseInc;
    if (armPhase >= 65536UL) {
      armPhase -= 65536UL;
      if (armSteps != armPlayStopSteps) { doArm = true; armSteps += armPlayDir; }
      else { armPlayEn = false; }
    }
  }
  uint8_t mask = doArm ? (_BV(PD2) | _BV(PD4)) : _BV(PD2);
  PORTD |= mask;
  pos += dirSign;
  if (!continuous) remaining--;
  delayMicroseconds(5);                // DRV8825 >= 1.9 us pulse width (5 us gives clean margin)
  PORTD &= ~mask;
}

void setThetaDir(int8_t s) {
  dirSign = s;
  digitalWrite(PIN_DIR, ((s > 0) ^ THETA_DIR_INVERT) ? HIGH : LOW);
  delayMicroseconds(5);
}

void setArmDir(int8_t s) {
  digitalWrite(PIN_YDIR, ((s > 0) ^ ARM_DIR_INVERT) ? HIGH : LOW);
  delayMicroseconds(5);
}

void stepArmOnce(int8_t s) {
  setArmDir(s);
  digitalWrite(PIN_YSTEP, HIGH);
  delayMicroseconds(5);                // DRV8825 >= 1.9 us
  digitalWrite(PIN_YSTEP, LOW);
  armSteps += s;
}

long readPos() { long p; noInterrupts(); p = pos; interrupts(); return p; }

void report(const char *tag) {
  Serial.print(tag); Serial.print(','); Serial.print(millis());
  Serial.print(','); Serial.println(readPos());
}

void startMove(long steps) {
  if (steps == 0) { report("DN"); return; }
  noInterrupts(); continuous = false; remaining = labs(steps); interrupts();
  setThetaDir(steps > 0 ? 1 : -1);
  stopping = false; moveActive = true;
  v = max(v, 20.0f);
  timerSetRate(v);
  report("MV");
}

void startContinuous(float degps) {
  if (degps == 0) { stopping = true; return; }
  int8_t s = degps > 0 ? 1 : -1;
  if (running && s != dirSign) { stopping = true; vTarget = 0; return; }
  noInterrupts(); continuous = true; interrupts();
  setThetaDir(s);
  vTarget = fabs(degps) * STEPS_PER_DEG;
  stopping = false;
  if (!running) { v = 20.0f; timerSetRate(v); report("MV"); }
}

void hardStop() {
  TIMSK1 &= ~_BV(OCIE1A);
  noInterrupts(); running = false; remaining = 0; continuous = false; armPlayEn = false; interrupts();
  v = 0; stopping = false; idxActive = false; moveActive = false; playActive = false;
}

void updateRamp(float dt) {
  if (!running) { v = 0; return; }
  float target;
  if (continuous) {
    target = stopping ? 0 : vTarget;
  } else {
    long rem; noInterrupts(); rem = remaining; interrupts();
    float vStop = sqrtf(2.0f * accel * (float)rem);
    target = stopping ? 0 : min(vmax, vStop);
  }
  if (v < target) v = min(target, v + accel * dt);
  else            v = max(target, v - accel * dt);
  if (v < 20.0f) {
    if ((continuous || stopping) && target == 0) { hardStop(); report("DN"); return; }
    v = 20.0f;
  }
  timerSetRate(v);
}

// ---------------- radial offset-arm motion (Z slot, D4/D7) ----------------
void reportRadial() {
  Serial.print(F("RD,")); Serial.print(millis()); Serial.print(',');
  Serial.print(readArmSteps()); Serial.print(',');
  Serial.print(currentRmm(), 3); Serial.print(',');
  Serial.println(currentPhiDeg(), 3);
}

// Smooth constant-acceleration trapezoidal ramp (zero abrupt start/stop kick)
void armMoveSteps(long dSteps) {
  long n = labs(dSteps);
  if (n == 0) { reportRadial(); return; }
  int8_t s = dSteps >= 0 ? 1 : -1;
  setArmDir(s);
  float vmaxA = armSpeedDegPerSec * ARM_STEPS_PER_DEG;
  if (vmaxA < 25.0f) vmaxA = 25.0f;
  if (vmaxA > 4000.0f) vmaxA = 4000.0f;
  float accA = armAccelDegPerSec2 * ARM_STEPS_PER_DEG;
  const float vMin = 20.0f;
  for (long i = 0; i < n; i++) {
    if (Serial.peek() == 'X' || Serial.peek() == 'x') break;
    long edge = min(i, n - 1 - i);
    float r = sqrtf(vMin * vMin + 2.0f * accA * (float)edge);
    if (r > vmaxA) r = vmaxA;
    unsigned long interval = (unsigned long)(1000000.0f / r);
    PORTD |= _BV(PD4);
    delayMicroseconds(5);              // DRV8825 >= 1.9 us (delayMicroseconds(2) is ~1.4 us on Uno!)
    PORTD &= ~_BV(PD4);
    armSteps += s;
    if (interval > 16000UL) { delay(interval / 1000UL); delayMicroseconds(interval % 1000UL); }
    else delayMicroseconds(interval);
  }
  reportRadial();
}

void moveToRadius(float rTarget) {
  if (rTarget < R_MIN || rTarget > R_MAX) {
    Serial.println(F("ERR,radius out of range [54..153] mm"));
    return;
  }
  armMoveSteps(rToArmSteps(rTarget) - readArmSteps());
}

// ---------------- PLAY: hardware-timed spiral rim -> center ----------------
// Compute smooth 16.16 fixed-point Z-steps-per-X-step ratio at radius r (pure float, no integer jitter)
uint32_t computeArmInc(float rNow, long curArm) {
  // Smooth floating-point local slope |d(armSteps)/dr| over 1.0 mm (no integer step quantization)
  float rHi = min(rNow + 0.5f, R_MAX);
  float rLo = max(rNow - 0.5f, R_MIN);
  float dr = rHi - rLo;
  float dArmPerMm = (dr > 0.01f) ? ((rToPhiDeg(rHi) - rToPhiDeg(rLo)) * ARM_STEPS_PER_DEG / dr) : 0.0f;
  float baseRatio = (playPitch / (float)STEPS_PER_REV) * dArmPerMm;
  // Floating-point target avoids +/-1 step sawtooth bursts; ultra-gentle trim prevents stalls/surges
  float targetArmF = (rToPhiDeg(rNow) - 90.0f) * ARM_STEPS_PER_DEG;
  float err = (float)curArm - targetArmF;
  float ratio = baseRatio + err / 8000.0f;
  float lo = baseRatio * 0.5f;
  float hi = baseRatio * 1.5f;
  if (ratio < lo) ratio = lo;
  if (ratio > hi) ratio = hi;
  if (ratio < 0.0f) ratio = 0.0f;
  if (ratio > 0.95f) ratio = 0.95f;
  return (uint32_t)(ratio * 65536.0f + 0.5f);
}

bool startPlay(float degps, float pitchMm, float rStart, float rEnd, float clvMms = 0.0f) {
  if (running) hardStop();
  if (degps == 0.0f) degps = 20.0f;
  if (pitchMm <= 0.0f) pitchMm = 5.0f;
  if (rStart < R_MIN) rStart = R_MIN;
  if (rStart > R_MAX) rStart = R_MAX;
  if (rEnd   < R_MIN) rEnd   = R_MIN;
  if (rEnd   > R_MAX) rEnd   = R_MAX;
  if (rStart <= rEnd) {
    Serial.println(F("ERR,PLAY needs r_start > r_end"));
    return false;
  }
  // 1) Seek smoothly to outer starting rim (default 146.0 mm)
  moveToRadius(rStart);
  // 2) Latch direction & hardware-timed DDS ratio for inward spiral
  setArmDir(-1);
  playStartPos = readPos();
  playRStart = rStart;
  playREnd   = rEnd;
  playPitch  = pitchMm;
  playCLV    = clvMms;
  long endSteps = rToArmSteps(rEnd);
  uint32_t inc0 = computeArmInc(rStart, readArmSteps());
  noInterrupts();
  armPlayDir       = -1;
  armPlayStopSteps = endSteps;
  armPhase         = 0;
  armPhaseInc      = inc0;
  armPlayEn        = true;
  interrupts();
  playActive = true;
  playLastUpdateMs = millis();
  playLastReportMs = millis();
  startContinuous(degps);
  return true;
}

void updatePlay() {
  if (!playActive) return;
  unsigned long nowMs = millis();
  // Update DDS step ratio & CLV angular speed smoothly at 50 Hz (every 20 ms)
  if (nowMs - playLastUpdateMs >= 20UL) {
    playLastUpdateMs = nowMs;
    long pNow = readPos();
    long aNow = readArmSteps();
    float revs = fabsf((float)(pNow - playStartPos)) / (float)STEPS_PER_REV;
    float rTarget = playRStart - playPitch * revs;
    if (rTarget <= playREnd || !armPlayEn) {
      if (aNow <= armPlayStopSteps) {
        noInterrupts(); armPlayEn = false; interrupts();
        playActive = false;
        playCLV = 0.0f;
        stopping = true;               // smooth ramped stop on theta
        reportRadial();
        return;
      }
      rTarget = playREnd;
    }
    if (playCLV > 0.0f && rTarget > 10.0f) {
      float degpsNow = (playCLV / rTarget) * (180.0f / (float)M_PI);
      if (degpsNow > 180.0f) degpsNow = 180.0f;
      vTarget = degpsNow * STEPS_PER_DEG;
    }
    uint32_t newInc = computeArmInc(rTarget, aNow);
    noInterrupts(); armPhaseInc = newInc; interrupts();
  }

  // Periodic 5 Hz telemetry line for video sync: PL,<t>,<theta_steps>,<theta_deg>,<r_mm>,<phi_deg>
  if (nowMs - playLastReportMs >= 200UL) {
    playLastReportMs = nowMs;
    long pNow = readPos();
    Serial.print(F("PL,")); Serial.print(nowMs); Serial.print(',');
    Serial.print(pNow); Serial.print(',');
    Serial.print(pNow / STEPS_PER_DEG, 2); Serial.print(',');
    Serial.print(currentRmm(), 3); Serial.print(',');
    Serial.println(currentPhiDeg(), 3);
  }
}

// ---------------- parser ----------------
int sscanf_floats(char *s, float *a, float *b, float *c, float *d) {
  float *out[4] = {a, b, c, d}; int n = 0;
  while (*s && n < 4) {
    while (*s == ' ' || *s == ',' || *s == '\t') s++;
    if (!*s) break;
    char *end; double val = strtod(s, &end);
    if (end == s) break;
    *out[n++] = (float)val; s = end;
    if (*s == 'x' || *s == 'X') s++;   // allow magnification suffix e.g. "30x", "50x"
  }
  return n;
}

bool startsWithWord(const char *line, const char *word) {
  while (*word) {
    if (toupper((unsigned char)*line) != toupper((unsigned char)*word)) return false;
    line++; word++;
  }
  return (*line == '\0' || *line == ' ' || *line == ',' || *line == '\t');
}

char buf[64]; uint8_t blen = 0;

void handle(char *line) {
  while (*line == ' ' || *line == '\t') line++;
  if (!*line) return;

  // PLAY [mag] [minutes] [r_start] [r_end]  (Constant Linear Velocity whole-disk microscope scan!)
  if (startsWithWord(line, "PLAY")) {
    char *args = line + 4;
    float mag = 30.0f, mins = 5.0f, r0 = 146.0f, r1 = 58.0f;
    sscanf_floats(args, &mag, &mins, &r0, &r1);
    if (mag  <= 1.0f)  mag  = 30.0f;
    if (mins <= 0.05f) mins = 5.0f;
    // Keyence VHX 4:3 short-axis FOV_V = 229.5 / mag mm -> 30% radial overlap pitch
    float pitch = (VHX_FOV_V_1X_MM / mag) * (1.0f - PLAY_OVERLAP_FRAC);
    // Exact spiral arc length L = pi * (r0^2 - r1^2) / pitch -> constant linear velocity v = L / (60*mins)
    float arcMm = (float)M_PI * (r0 * r0 - r1 * r1) / pitch;
    float vMms  = arcMm / (mins * 60.0f);
    float wStart = (vMms / r0) * (180.0f / (float)M_PI);
    float wEnd   = (vMms / r1) * (180.0f / (float)M_PI);
    if (wStart > 180.0f) wStart = 180.0f;
    if (wEnd   > 180.0f) wEnd   = 180.0f;
    if (startPlay(wStart, pitch, r0, r1, vMms)) {
      Serial.print(F("OK,PLAY,mag=")); Serial.print(mag, 0); Serial.print('x');
      Serial.print(F(",min=")); Serial.print(mins, 2);
      Serial.print(F(",pitch=")); Serial.print(pitch, 2);
      Serial.print(F(",v_mms=")); Serial.print(vMms, 2);
      Serial.print(F(",w=")); Serial.print(wStart, 1);
      Serial.print(F("..")); Serial.println(wEnd, 1);
    }
    return;
  }

  // Raw CAV spiral command: L <deg_s> <pitch_mm> [r_start] [r_end]
  if (startsWithWord(line, "L")) {
    char *args = line + 1;
    float a = 20.0f, b = 5.0f, d = 146.0f, e = 58.0f;
    sscanf_floats(args, &a, &b, &d, &e);
    if (startPlay(a, b, d, e, 0.0f)) Serial.println(F("OK,L"));
    return;
  }

  char c = toupper((unsigned char)line[0]);
  char *args = line + 1;
  float a = 0, b = 0, d = 0, e = 0;
  int n = sscanf_floats(args, &a, &b, &d, &e);
  switch (c) {
    case 'V': playActive = false; noInterrupts(); armPlayEn = false; interrupts(); startContinuous(a); break;
    case 'M': idxActive = false; playActive = false; noInterrupts(); armPlayEn = false; interrupts(); startMove(lroundf(a * STEPS_PER_DEG)); break;
    case 'A': idxActive = false; playActive = false; noInterrupts(); armPlayEn = false; interrupts(); startMove(lroundf(a * STEPS_PER_DEG) - readPos()); break;
    case 'I':
      if (n < 3) { Serial.println(F("ERR,I needs step_deg dwell_ms count")); return; }
      playActive = false; noInterrupts(); armPlayEn = false; interrupts();
      idxStep = lroundf(a * STEPS_PER_DEG); idxDwell = (unsigned long)b;
      idxCount = (long)d; idxSettle = n >= 4 ? (unsigned long)e : 300;
      idxDone = 0; idxActive = true; idxPhase = IDX_MOVE; startMove(idxStep);
      break;
    case 'S': idxActive = false; playActive = false; noInterrupts(); armPlayEn = false; interrupts(); stopping = true; break;
    case 'X': hardStop(); report("DN"); break;
    case 'Z': noInterrupts(); pos = 0; interrupts(); break;
    case 'P': {
      long p = readPos();
      Serial.print(F("POS,")); Serial.print(millis()); Serial.print(',');
      Serial.print(p); Serial.print(','); Serial.println(p / STEPS_PER_DEG, 4);
      return; }
    case 'R': if (a > 0) vmax = a * STEPS_PER_DEG; break;
    case 'C': if (a > 0) accel = a * STEPS_PER_DEG; break;
    case 'E': digitalWrite(PIN_EN, a > 0 ? LOW : HIGH); break;
    case 'G':
      if (running) { Serial.println(F("ERR,stop theta before radial move")); return; }
      moveToRadius(a); break;
    case 'Y':
      if (running) { Serial.println(F("ERR,stop theta before radial move")); return; }
      moveToRadius(currentRmm() + a); break;
    case 'F':
      if (running) { Serial.println(F("ERR,stop theta before arm move")); return; }
      armMoveSteps(lroundf(a * ARM_STEPS_PER_DEG)); break;
    case 'W': if (a > 0) armSpeedDegPerSec = a; break;
    case 'K': {
      float rCal = (n >= 1) ? a : R_MIN;
      long calSteps = rToArmSteps(rCal);
      noInterrupts(); armSteps = calSteps; interrupts();
      reportRadial(); break; }
    case 'Q': reportRadial(); return;
    default: Serial.println(F("ERR,unknown command")); return;
  }
  Serial.print(F("OK,")); Serial.println(c);
}

void setup() {
  pinMode(PIN_STEP, OUTPUT); pinMode(PIN_DIR, OUTPUT);
  pinMode(PIN_YSTEP, OUTPUT); pinMode(PIN_YDIR, OUTPUT);
  pinMode(PIN_EN, OUTPUT); digitalWrite(PIN_EN, LOW);
  TCCR1A = 0; TCCR1B = 0; TIMSK1 = 0;
  Serial.begin(115200);
  Serial.print(F("READY,CPI-TT-005,theta=")); Serial.print(STEPS_PER_REV);
  Serial.print(F(",arm=")); Serial.println(ARM_STEPS_PER_REV);
}

void loop() {
  static unsigned long tPrev = micros();
  unsigned long now = micros();
  if (now - tPrev >= 1000) {
    float dt = (now - tPrev) * 1e-6f; tPrev = now;
    updateRamp(dt);
    if (moveActive && !running) { moveActive = false; v = 0; if (!idxActive) report("DN"); }
  }
  if (playActive) updatePlay();
  if (idxActive && !running) {
    unsigned long t = millis();
    if (idxPhase == IDX_MOVE) { idxPhase = IDX_SETTLE; idxT0 = t; }
    else if (idxPhase == IDX_SETTLE && t - idxT0 >= idxSettle) {
      idxPhase = IDX_DWELL; idxT0 = t; idxDone++;
      Serial.print(F("DW,")); Serial.print(t); Serial.print(',');
      Serial.print(readPos()); Serial.print(','); Serial.println(idxDone);
    }
    else if (idxPhase == IDX_DWELL && t - idxT0 >= idxDwell) {
      if (idxCount > 0 && idxDone >= idxCount) { idxActive = false; report("DN"); }
      else { idxPhase = IDX_MOVE; startMove(idxStep); }
    }
  }
  while (Serial.available()) {
    char ch = Serial.read();
    if (ch == '\n' || ch == '\r') {
      if (blen) { buf[blen] = 0; handle(buf); blen = 0; }
    } else if (blen < sizeof(buf) - 1) buf[blen++] = ch;
  }
}
