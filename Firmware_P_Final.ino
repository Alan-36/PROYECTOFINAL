/*
  Proyecto Final · Medición Diferencial Dual-PPG + ECG (INT corregido)
  Placa: ESP32 Dev Module | Monitor / Serial: 460800 baudios
  Conexiones:
  - AD8232:           3.3V -> 3V3 | GND -> GND | OUTPUT -> GPIO 34
  - MAX30102 Oreja:   VIN  -> 3V3 | GND -> GND | SDA -> GPIO 21 | SCL -> GPIO 22 | INT -> GPIO 27 (Wire)
  - MAX30102 Dedo:    VIN  -> 3V3 | GND -> GND | SDA -> GPIO 18 | SCL -> GPIO 19 | INT -> GPIO 26 (Wire1)
*/

#include <Wire.h>
#include "MAX30105.h"

MAX30105 sensorOreja; // Bus Wire  (Proximal - Lóbulo de oreja derecha)
MAX30105 sensorDedo;  // Bus Wire1 (Distal   - Dedo índice derecho)

// --- PARÁMETROS CALIBRABLES (Rango obligatorio: 0x1F a 0x3F) ---
const byte LED_BRIGHTNESS_OREJA = 0x32; // Ajustar para lograr 40% - 75% en oreja
const byte LED_BRIGHTNESS_DEDO  = 0x2A; // Ajustar para lograr 40% - 75% en dedo

static_assert(LED_BRIGHTNESS_OREJA >= 0x1F && LED_BRIGHTNESS_OREJA <= 0x3F, "LED_BRIGHTNESS_OREJA fuera de rango (0x1F-0x3F)");
static_assert(LED_BRIGHTNESS_DEDO  >= 0x1F && LED_BRIGHTNESS_DEDO  <= 0x3F, "LED_BRIGHTNESS_DEDO fuera de rango (0x1F-0x3F)");

// --- CONFIGURACIÓN FIJA DEL PROTOCOLO ---
const int  PIN_ECG_ADC  = 34;
const int  PIN_INT1     = 26;   // Interrupción MAX30102 Oreja
const int  PIN_INT2     = 27;   // Interrupción MAX30102 Dedo

const byte SAMPLE_AVG   = 1;    // Sin promediado interno
const byte LED_MODE     = 2;    // Modo SpO2 (Rojo + IR 880 nm)
const int  SAMPLE_RATE  = 400;  // 400 Hz ópticos (Ts = 2.5 ms)
const int  PULSE_WIDTH  = 411;  // 411 us (Resolución ADC 18 bits)
const int  ADC_RANGE    = 4096; // Rango dinámico 4096 nA

volatile bool intOrejaLista = false;
volatile bool intDedoLista  = false;
volatile bool tick1kHz      = false;

bool     adquiriendo     = false;
char     etapaActual     = '0';
uint32_t tiempoInicio_us = 0;
uint32_t ultimoIR_Oreja  = 0;
uint32_t ultimoIR_Dedo   = 0;

hw_timer_t *timer1kHz = NULL;

void IRAM_ATTR onIntOreja()  { intOrejaLista = true; }
void IRAM_ATTR onIntDedo()   { intDedoLista  = true; }
void IRAM_ATTR onTimer1kHz() { tick1kHz      = true; }

void setup() {
  Serial.setTxBufferSize(4096);
  Serial.begin(460800);
  while (!Serial);

  analogReadResolution(12);
  pinMode(PIN_INT1, INPUT_PULLUP);
  pinMode(PIN_INT2, INPUT_PULLUP);

  Wire.begin(18, 19, 400000);
  Wire1.begin(21, 22, 400000);

  if (!sensorOreja.begin(Wire, I2C_SPEED_FAST)) {
    Serial.println("# ERROR_CRITICO: MAX30102 Oreja (Wire: SDA=18, SCL=19) no detectado.");
    while (1) delay(1000);
  }

  if (!sensorDedo.begin(Wire1, I2C_SPEED_FAST)) {
    Serial.println("# ERROR_CRITICO: MAX30102 Dedo (Wire1: SDA=21, SCL=22) no detectado.");
    while (1) delay(1000);
  }

  sensorOreja.setup(LED_BRIGHTNESS_OREJA, SAMPLE_AVG, LED_MODE, SAMPLE_RATE, PULSE_WIDTH, ADC_RANGE);
  sensorDedo.setup(LED_BRIGHTNESS_DEDO,   SAMPLE_AVG, LED_MODE, SAMPLE_RATE, PULSE_WIDTH, ADC_RANGE);

  // Secuencia limpia para evitar que INT quede enclavado en LOW antes de attachInterrupt
  sensorOreja.shutDown();
  sensorDedo.shutDown();

  sensorOreja.clearFIFO();
  sensorDedo.clearFIFO();
  sensorOreja.getINT1();
  sensorOreja.getINT2();
  sensorDedo.getINT1();
  sensorDedo.getINT2();

  sensorOreja.enableDATARDY();
  sensorDedo.enableDATARDY();

  attachInterrupt(digitalPinToInterrupt(PIN_INT1), onIntOreja, FALLING);
  attachInterrupt(digitalPinToInterrupt(PIN_INT2), onIntDedo,  FALLING);

  sensorOreja.wakeUp();
  sensorDedo.wakeUp();

#if defined(ESP_ARDUINO_VERSION_MAJOR) && (ESP_ARDUINO_VERSION_MAJOR >= 3)
  timer1kHz = timerBegin(1000000);
  timerAttachInterrupt(timer1kHz, &onTimer1kHz);
  timerAlarm(timer1kHz, 1000, true, 0);
#else
  timer1kHz = timerBegin(0, 80, true);
  timerAttachInterrupt(timer1kHz, &onTimer1kHz, true);
  timerAlarmWrite(timer1kHz, 1000, true);
  timerAlarmEnable(timer1kHz);
#endif

  Serial.println("# SISTEMA DUAL-PPG + ECG LISTO (1000 Hz ECG / 400 Hz Dual-MAX30102)");
}

void loop() {
  if (Serial.available() > 0) {
    char cmd = Serial.read();

    if (!adquiriendo && (cmd == 'S' || cmd == 's')) {
      sensorOreja.clearFIFO();
      sensorDedo.clearFIFO();
      sensorOreja.getINT1();
      sensorDedo.getINT1();
      intOrejaLista   = false;
      intDedoLista    = false;
      etapaActual     = '0';
      tiempoInicio_us = micros();
      tick1kHz        = false;
      Serial.println("Tiempo_us,Etapa,ECG,PPG_OREJA_IR,PPG_DEDO_IR");
      adquiriendo = true;
    }
    else if (adquiriendo) {
      if (cmd == '0' || cmd == '1' || cmd == '2' || cmd == '3') {
        etapaActual = cmd;
      } else if (cmd == 'X' || cmd == 'x') {
        adquiriendo = false;
        Serial.println("% FIN CAPTURA: Registro finalizado por el usuario.");
      }
    }
  }

  // Atención inmediata a interrupción del sensor proximal (Oreja 400 Hz)
  if (intOrejaLista || digitalRead(PIN_INT1) == LOW) {
    intOrejaLista = false;
    sensorOreja.getINT1();
    sensorOreja.check();
    while (sensorOreja.available()) {
      ultimoIR_Oreja = sensorOreja.getFIFOIR();
      sensorOreja.nextSample();
    }
  }

  // Atención inmediata a interrupción del sensor distal (Dedo 400 Hz)
  if (intDedoLista || digitalRead(PIN_INT2) == LOW) {
    intDedoLista = false;
    sensorDedo.getINT1();
    sensorDedo.check();
    while (sensorDedo.available()) {
      ultimoIR_Dedo = sensorDedo.getFIFOIR();
      sensorDedo.nextSample();
    }
  }

  // Muestreo de ECG y transmisión síncrona a 1000 Hz
  if (adquiriendo && tick1kHz) {
    tick1kHz = false;
    uint32_t t_rel_us = micros() - tiempoInicio_us;
    int ecg_raw = analogRead(PIN_ECG_ADC);

    Serial.print(t_rel_us);
    Serial.print(",");
    Serial.print(etapaActual);
    Serial.print(",");
    Serial.print(ecg_raw);
    Serial.print(",");
    Serial.print(ultimoIR_Oreja);
    Serial.print(",");
    Serial.println(ultimoIR_Dedo);
  }
}