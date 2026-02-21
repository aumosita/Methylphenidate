# Methylphenidate

`Methylphenidate` is a lightweight macOS menu bar app that keeps your Mac awake (similar to Caffeine/Amphetamine).

## Features

- Menu bar toggle (`Enable Keep Awake` / `Disable Keep Awake`)
- Keep-awake mode selection:
  - `Prevent System Sleep + Display Sleep`
  - `Prevent System Sleep Only`
- Timer presets:
  - `15 / 30 / 60` minute keep-awake sessions
  - `No Timer` for indefinite mode
- Menu bar live status:
  - `MPH OFF`
  - `MPH ON`
  - `MPH Xm` (remaining time)
- Saved preferences:
  - Keep-awake mode
  - `Enable Keep Awake at Launch`
- Real `Launch at Login` toggle
  - Uses macOS login item registration when running from `.app`

## Run

```bash
swift run
```

## Build

```bash
swift build -c release
```

## Build `.app` Bundle (Personal Distribution)

```bash
./scripts/build_app.sh
```

Output app path:

```text
dist/Methylphenidate.app
```

Optional build metadata overrides:

```bash
APP_VERSION=1.2.0 APP_BUILD=12 BUNDLE_ID=com.yourname.methylphenidate ./scripts/build_app.sh
```

Notes:
- `VERSION` file is used as default `CFBundleShortVersionString`
- First run to enable Login at Login should be from the built `.app` bundle
- Closed-display mode (keeping awake with the laptop lid closed) is not supported because public macOS power assertions used by this app cannot reliably override lid-closure sleep behavior.
