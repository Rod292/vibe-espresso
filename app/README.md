# The iPhone app

SwiftUI, iOS 17 or later. It talks to the hub over your Wi-Fi, keeps a copy of everything, and sends your changes later if the hub is off.

- **Home**: guidance before the shot, live weight and time, result and tasting note. Also on the lock screen during a shot.
- **Coffees**: bags, stock, grind and recipe. Add one by hand, from a photo of the label, or from the roaster's page.
- **History**: every shot with its curve, ratings, latte photos.
- **Stats**: spending, consistency, stock, maintenance reminders.
- **Assistant**: ask Claude about your own shots. Needs your own API key, kept in the iPhone's Keychain and billed to you. So do label photos and roaster pages.

There is also a home screen widget and a Siri shortcut.

## Build it

It isn't on the App Store. You need a Mac with Xcode and an Apple account. With a free account, the app must be reinstalled every seven days.

```sh
brew install xcodegen
cd app
cat > Local.xcconfig <<END
DEVELOPMENT_TEAM = YOURTEAMID
APP_ID = com.yourname.cafe
END
xcodegen generate
open Cafe.xcodeproj
```

Pick your iPhone and press Run. Git ignores `Local.xcconfig`. The hub's address is in the settings, `espresso-hub.local` by default.

No iPhone? The hub's web page does the essentials on any phone.

## Tests

```sh
sh Tests/run-bags.sh
sh Tests/run-trace.sh
```
