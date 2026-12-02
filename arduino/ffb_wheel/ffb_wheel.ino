// FFB steering wheel and pedals for FFB Game (scripts/arduino_link.gd).
//
// Sends    "I,<encoder>,<throttle_adc>,<brake_adc>,<buttons>\n" every 4 ms.
// Receives "F,<-255..255>\n"  motor command, positive = clockwise
//          "Z\n"              current wheel position becomes centre
// The motor is switched off when no "F" line arrives for 200 ms.
//
// Default wiring (change the pins below to match the build):
//   Quadrature encoder A/B  -> D2, D3 (interrupt pins on Uno/Nano)
//   Throttle / brake pots   -> A0, A1
//   Button (forward/reverse)-> D4 to GND (internal pull-up)
//   BTS7960 motor driver    -> RPWM D5, LPWM D6, R_EN and L_EN D7
// Without an encoder, define STEERING_POT and wire a potentiometer to A2.

// #define STEERING_POT
const uint8_t ENCODER_A = 2;
const uint8_t ENCODER_B = 3;
const uint8_t STEERING_POT_PIN = A2;
const uint8_t THROTTLE_PIN = A0;
const uint8_t BRAKE_PIN = A1;
const uint8_t BUTTON_PIN = 4;
const uint8_t MOTOR_RPWM = 5;
const uint8_t MOTOR_LPWM = 6;
const uint8_t MOTOR_ENABLE = 7;

const unsigned long REPORT_INTERVAL_US = 4000;
const unsigned long COMMAND_TIMEOUT_MS = 200;
const int MAX_PWM = 255;

volatile long encoderCount = 0;
long centreOffset = 0;
unsigned long lastReportUs = 0;
unsigned long lastCommandMs = 0;
char line[24];
uint8_t lineLength = 0;

#ifndef STEERING_POT
// Full quadrature decoding: every edge of A and B counts, so a 600-pulse
// encoder gives 2400 counts per turn.
void onEncoderEdge() {
  static uint8_t previous = 0;
  static const int8_t table[16] = {0, -1, 1, 0, 1, 0, 0, -1, -1, 0, 0, 1, 0, 1, -1, 0};
  uint8_t state = (digitalRead(ENCODER_A) << 1) | digitalRead(ENCODER_B);
  encoderCount += table[(previous << 2) | state];
  previous = state;
}
#endif

void setMotor(int command) {
  command = constrain(command, -MAX_PWM, MAX_PWM);
  if (command >= 0) {
    analogWrite(MOTOR_LPWM, 0);
    analogWrite(MOTOR_RPWM, command);
  } else {
    analogWrite(MOTOR_RPWM, 0);
    analogWrite(MOTOR_LPWM, -command);
  }
}

long steeringCounts() {
#ifdef STEERING_POT
  return analogRead(STEERING_POT_PIN) - 512 - centreOffset;
#else
  noInterrupts();
  long count = encoderCount;
  interrupts();
  return count - centreOffset;
#endif
}

void handleLine() {
  line[lineLength] = '\0';
  if (line[0] == 'F' && line[1] == ',') {
    setMotor(atoi(line + 2));
    lastCommandMs = millis();
  } else if (line[0] == 'Z') {
    centreOffset += steeringCounts();
  }
  lineLength = 0;
}

void setup() {
  Serial.begin(115200);
  pinMode(BUTTON_PIN, INPUT_PULLUP);
  pinMode(MOTOR_RPWM, OUTPUT);
  pinMode(MOTOR_LPWM, OUTPUT);
  pinMode(MOTOR_ENABLE, OUTPUT);
  digitalWrite(MOTOR_ENABLE, HIGH);
  setMotor(0);
#ifndef STEERING_POT
  pinMode(ENCODER_A, INPUT_PULLUP);
  pinMode(ENCODER_B, INPUT_PULLUP);
  attachInterrupt(digitalPinToInterrupt(ENCODER_A), onEncoderEdge, CHANGE);
  attachInterrupt(digitalPinToInterrupt(ENCODER_B), onEncoderEdge, CHANGE);
#endif
}

void loop() {
  while (Serial.available() > 0) {
    char c = Serial.read();
    if (c == '\n') {
      handleLine();
    } else if (c != '\r' && lineLength < sizeof(line) - 1) {
      line[lineLength++] = c;
    }
  }

  // Safety: no commands from the game, no motor torque.
  if (millis() - lastCommandMs > COMMAND_TIMEOUT_MS) {
    setMotor(0);
  }

  unsigned long now = micros();
  if (now - lastReportUs >= REPORT_INTERVAL_US) {
    lastReportUs = now;
    int buttons = digitalRead(BUTTON_PIN) == LOW ? 1 : 0;
    Serial.print("I,");
    Serial.print(steeringCounts());
    Serial.print(',');
    Serial.print(analogRead(THROTTLE_PIN));
    Serial.print(',');
    Serial.print(analogRead(BRAKE_PIN));
    Serial.print(',');
    Serial.println(buttons);
  }
}
