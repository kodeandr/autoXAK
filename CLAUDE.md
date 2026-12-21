# autoXAK — rules for working in this repository

These rules are binding for every session and every agent. They exist because
this project has real users on iPhones and Android phones, and "it looks right"
has already shipped two production bugs.

## 1. Nothing is done without a real run

A task is **not** complete, and must **not** be committed, until the matching
verification script has been run to green:

| Changed | Required run |
|---|---|
| anything under `app/` or `static/` | `scripts/verify_web.ps1` |
| anything under `mobile/` | `scripts/verify_android.ps1` |
| both | both |

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/verify_web.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/verify_android.ps1
```

`verify_web.ps1` starts an isolated Postgres when none is running, runs the
whole pytest suite (including the 20-minute iPhone trip), boots the live API,
seeds it, and runs every suite in `tests/browser/`. `verify_android.ps1` checks
the manifest, runs `flutter analyze --fatal-infos` and `flutter test`, builds a
real `--release` APK, and — when a phone is attached — installs it, clears app
data, and drives the guest login against `https://autoxak.ru`.

Artifacts land in `C:\Temp\autoxak_verify\`. **Open the screenshots and read the
logcat**; a green script is not a substitute for looking.

## 2. Every bug starts as a failing test

Reproduce first. Write a test that fails for the reason the user described, watch
it fail, then fix. `tests/test_long_trip_upload.py` is the model: it keeps the
old broken sanitizer next to the new one so the regression stays visible.

## 3. Never lie in the interface

A `4xx`/`5xx` response is a server answer, not an absent network. Show the status
and the server's own reason — `Ошибка сервера (HTTP 422)` — using
`AutoXAKSession.describeFailure`. The string `синхронизируется при появлении
сети` must never appear for a request the server rejected.

## 4. Commits

Never `git add -A`: the repository root holds untracked `data/` and `stage_*`
artifacts. Stage explicit paths only.

## 5. Reporting

After any fix, report actual evidence, not intentions:

- the HTTP status code and the measured response time;
- the balance / trip-count change;
- `adb logcat` free of `FATAL EXCEPTION`, `SocketException`, `Failed host lookup`, `422`, `500`;
- what the screenshots show.

## 6. Environment traps

- The repository path contains Cyrillic characters. Build Android from an ASCII
  mirror: `robocopy mobile C:\src\autoxak_apk /MIR /XD build .dart_tool .gradle`,
  then `flutter build apk --release --dart-define=FLAVOR=prod` in that mirror.
- Browser suites need `CHROMIUM_PATH` on Windows; the scripts resolve it from
  `%LOCALAPPDATA%\ms-playwright` or system Chrome automatically.
- `adb` may not be on `PATH`: `%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe`.
- Three tests (`test_server_audit`, two in `test_staging_deployment`) assert
  POSIX `0o600` permissions and a Bash script; `verify_web.ps1` deselects them
  on Windows by design.
- A Flutter **release** build exposes no text to the accessibility tree, so
  `uiautomator dump` returns empty nodes. `verify_android.ps1` finds the guest
  button as the widest horizontal lime band (the car logo is the same colour
  but far narrower), and treats "the wide lime band is gone" as the login
  proof. Do not compare whole-screen hashes: the status-bar clock always
  changes and turns a failed login into a false pass.
- A connected phone can be offline (`dumpsys connectivity` → "Active default
  network: none"). Guest login then fails with no app-side error; check the
  network before blaming the build.
- `$pid` is read-only in PowerShell; use another variable name.
- Windows PowerShell 5.1 misparses Cyrillic/em-dashes in `.ps1` files that lack
  a UTF-8 BOM. Keep the BOM, or keep scripts ASCII-only.
