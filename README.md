# Vestra Pulse

Vestra for Android phones, built with Flutter and Riverpod. The computer app lives in [Vestra](https://github.com/amabee/Vestra).

Pulse is in early development. There is no download yet.

## What works

- Home with your next episode, what is out today, and popular shows from AniList
- Search, title pages and episode lists
- Watching through sources you add from the [Foundry](https://github.com/amabee/Foundry) list
- Progress, resume, next episode, and Watching, Planned and Done lists
- Dark and light themes

Manga, downloads, AniList sign-in, plugins and linking to the computer app are not built yet.

## Run it

You need Flutter 3.44 or newer, and the Android SDK with its NDK and CMake.

```
flutter pub get
flutter run --release
```

## Test it

```
flutter test
flutter test integration_test/app_test.dart -d <phone>
```

The phone test plays a free Blender Foundation film. It installs a test build and removes the app afterwards, including anything saved in it.

## Where things are

| Folder | What it holds |
|---|---|
| `lib/features` | Screens |
| `lib/data` | AniList, and lists and progress saved on the phone |
| `lib/sources` | Running sources safely, their network rules, and matching titles |
| `native` | The QuickJS engine that sources run in |
| `design` | The design rules |

Each source runs in its own engine with limits on time and memory. It can reach only the sites shown when you add it.

MIT; see [LICENSE](LICENSE). QuickJS-ng and Mona Sans keep their own licenses, in `native/quickjs/LICENSE` and `assets/fonts/OFL.txt`.
Never commit account tokens or signing keys.
