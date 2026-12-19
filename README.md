# Sabae Caddie — SABERA golf caddie

Smart-glasses golf caddie built at **SABERA 1 DAY HACKATHON (2026-12-19)**.
Keep your head down: the pin direction, wind and your head-up angle are shown on the SABERA glasses.

顔を上げずに打つための、SABERA グラス用ゴルフキャディです。会場ではボールを打てないため、簡易ゴルフゲーム（3ホール）でデモします。

## What it does

- **Radar on the glasses**: two radar gauges (pin direction / wind) that follow your head direction (glass IMU). Single tap freezes the radar (`dashboard` branch).
- **Head-up measurement**: the glass IMU measures how much your head moved around impact (NICE / OK / HEAD UP).
- **After the shot**: NICE SHOT animation on the glasses, then the shot details (`main`) or a measured-data dashboard with real weather from Open-Meteo (`dashboard`).
- **Phone app**: wind circle and distance map that follow the head direction, swing meter, scoreboard.

## SDK changes

- IMU (accelerometer / gyro, SDK pitch/yaw) streamed from Kotlin to Flutter via an EventChannel.
- Canvas images (8-bit gray) sent from Dart; only small markers are resent, so radar updates stay fast over BLE.
- Gyro bias calibration while the head is still (`dashboard`).

## Branches / tags

| ref | content |
|---|---|
| `demo-complete` (tag), `main` | version verified on SABERA_H1 at the hackathon |
| `dashboard` | measured-data dashboard, weather, gyro bias fix, radar freeze |

## Build

Only Android was tested (Pixel 10 + SABERA_H1). Flutter 3.50, JDK 17.

```
flutter pub get
flutter build apk --debug
```

The SDK is fetched from `https://sdk.sabera.glass/maven` (no auth). Based on the Sabera App SDK Flutter sample.

Main code: `lib/caddie/` (game, views, glass rendering), `lib/src/imu.dart`, `lib/src/glasses_sdk.dart`, `android/.../GlassesSdkPlugin.kt`.
