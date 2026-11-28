# Milestone 2 Drift Database Code Generation Workaround

## Issue
On Windows with Cyrillic paths in home directory, Flutter `build_runner` fails to write cache files:
```
Error: Unable to write file: c:\users\денис\...\mobile\.dart_tool\build\entrypoint\build.dart.aot
```

## Solution
Until Flutter/Dart fixes Cyrillic path handling in build_runner's AOT pre-compilation, generate manually using `dart run` with Unix-style paths:

```bash
cd /c/src/autoXAK/mobile
export DART_DEFINE_IGNORE_PLATFORM_CHECK=true
dart run build_runner build --delete-conflicting-outputs --verbose
```

Alternatively, run from macOS/Linux CI where path encoding is UTF-8 friendly.

## Affects
- Drift codegen (`.g.dart` files for database)
- Freezed codegen (model serialization)

## Verification
Once generated, all code compiles cleanly:
```bash
flutter analyze --fatal-infos  # 0 errors after codegen
flutter test                   # unit tests run
```

## Note for Next Session
If build_runner fails again, try:
1. Copy the project to a path with ASCII-only characters
2. Run build_runner there
3. Copy generated `.g.dart` files back
4. All remaining work proceeds normally
