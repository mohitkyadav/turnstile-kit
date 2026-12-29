# TurnstileKit

The Windows Phone turnstile for iOS apps: each element swings on a hinge at the screen's left edge, a few
milliseconds after the one above it, and the one you tapped leaves last. For SwiftUI and UIKit, iOS 17+.

## Add it

xcodegen (`project.yml`):

```yaml
packages:
  TurnstileKit:
    path: ../turnstile-kit
targets:
  MyApp:
    dependencies:
      - package: TurnstileKit
```

In Xcode: File → Add Package Dependencies → Add Local… → this folder.

## SwiftUI

`TurnstileStack` takes the place of `NavigationStack`. Mark the views that swing with `.turnstileItem()`.

```swift
import SwiftUI
import TurnstileKit

struct ContentView: View {
    @State private var path: [String] = []

    var body: some View {
        TurnstileStack(path: $path) {
            ScrollView {
                LazyVStack(alignment: .leading) {
                    Text("inbox").font(.largeTitle).turnstileItem()
                    ForEach(["Priya", "Jonas", "Aiko"], id: \.self) { name in
                        TurnstileLink(value: name) {      // a link is already an item
                            Text(name).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding()
            }
        } destination: { (name: String) in
            MessageView(name: name)
        }
    }
}

struct MessageView: View {
    let name: String
    @Environment(\.turnstile) private var turnstile

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(name).font(.largeTitle).turnstileItem()
            Text("See you at the station?").turnstileItem()
            Button("back") { turnstile.pop() }.turnstileItem()
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
```

- Move with `TurnstileLink`, with `@Environment(\.turnstile)` (`push`, `pop`, `popToRoot`, `isTurning`, `depth`),
  or by changing `path` yourself; several levels at once work too.
- A page with no items swings as one piece. Don't nest items.
- A swipe from the left edge goes back (`backSwipe: false` turns it off).
- Pages underneath stay alive, so they keep their state and scroll position.
- Routes must be `Hashable & Sendable`.
- Inside a `TurnstileStack`, `NavigationLink`, `navigationDestination` and the navigation bar don't apply:
  it is its own stack.

## UIKit

`TurnstileNavigationController` is a `UINavigationController` whose pushes and pops are turnstiles.

```swift
let navigation = TurnstileNavigationController(rootViewController: InboxController())
navigation.pushViewController(MessageController(), animated: true)
```

- Which views swing: a controller that adopts `TurnstileFeathering` lists them in `turnstileItems`. Otherwise
  the visible table or collection cells swing, or else the whole page.
- The tapped element is found from the last touch. Use `pushViewController(_:from:)` to name it yourself.
- Pushes and pops are ignored while a page is turning (`isTurning`).
- A left-edge swipe goes back (`backSwipeEnabled`).
- It is its own `delegate`; don't replace it.

For your own containers, `TurnstileAnimator.swing(_:in:_:_:tapped:at:timing:completion:)` swings any views.
After an out swing, the views stay hidden until you call `reset()` on the result.

## Tuning

Pass a `TurnstileTiming` (`timing:` on either stack):

```swift
var timing = TurnstileTiming.standard
timing.style = .wholePage   // or .feather
timing.speed = 0.2          // a fifth of the speed, for looking closely
```

All the defaults come from Windows Phone: 260 ms out with ease-in, 380 ms in with ease-out, 40 ms between
elements, 70 ms extra for the tapped one, 80° turns and a 1000 pt camera for a 360 pt wide screen.
With Reduce Motion on, pages fade instead of turning.

## How it's built

- `Motion.swift`: the maths, shared and tested on the Mac with `swift test`.
- UIKit: Core Animation animations scheduled up front, so the render server plays them.
- SwiftUI: an animated `projectionEffect` per item, using the same matrix and curves.
