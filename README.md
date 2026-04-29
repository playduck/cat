<p align="center">
  <img src="cats/kitty.png" alt="Cute Kitty" style="display: block; margin-left: auto; margin-right: auto; max-width: 50%; height: auto;"/>
</p>

# cat

Plays a random cat meow and floats a small flock of cats toward your cursor.

MacOS 14+ only, does not have a Linux or Windows version (yet).

May be used for good or evil.
May be with things other than cats, if you hate all cats and want to replace them with dogs, or frogs, or whatever.

## Usage

```
./play.sh
```

Each call:
- Picks a random `.mp3` from `sounds/` and plays it via `mpg123`.
- Spawns a popup of 6 cats picked at random from `cats/`. They enter from a random screen edge, seek the mouse cursor with separation, bump and spin off each other, and trail glitter sampled from each cat's own colors.
- Auto-rebuilds the `cat_popup` binary from `cat_popup.swift` if the source is newer than the binary. The build uses an `mkdir`-based lock so concurrent invocations don't race.
- Skips spawning a popup if `MAX_POPUPS` (default 10) are already running. Audio still plays.

The popup window is borderless, click-through, and never becomes key.
It sits on top of the active app without stealing focus.

## Installation

```
xcode-select --install
brew install mpg123
git clone https://github.com/playduck/cat.git
cd cat
chmod +x play.sh
```

## Hotkey

To bind `play.sh` to a hotkey, I use [skhd](https://github.com/asmvik/skhd).
Open `~/.skhdrc` and add a line like:

```
f13: sh /path/to/cat/play.sh
```

Additionally I use a keyboard by [nuphy](https://nuphy.com) which ship with a dedicated cat keycap which I map to `f13`.
Dedicated meow key.

## Adding cats

Drop any image with a transparent background into `cats/`. Supported extensions: `png`, `jpg`, `jpeg`, `gif`, `tiff`, `heic`. The popup will pick from whatever is there.

## Adding sounds

Drop any `.mp3` into `sounds/`. `play.sh` picks uniformly at random.

## Rebuilding the popup manually

`play.sh` does this for you when the source changes, but to do it by hand:

```
swiftc -O cat_popup.swift -o cat_popup
```

`-O` (optimized) gives a binary that's ~80KB and starts in ~30ms. Without it the binary is bigger and slower. Avoid running the popup via `swift cat_popup.swift …` — the interpreter eats ~900MB per process, vs ~165MB for the compiled binary, which matters when several popups are running concurrently.

## Knobs

In `play.sh`:
- `MAX_POPUPS` — concurrent popup ceiling. The total cat count caps at `MAX_POPUPS × catCount`.

In `cat_popup.swift`:
- `catCount` — cats per popup (default 6).
- `maxImgWidth` (in the `Cat(...)` call) — max cat size in pixels.
- `seekStrength`, `separationWeight`, `separationRadius`, `damping`, `maxForce` — flocking behavior.
- `angularDamping`, `maxAngularVelocity`, `collisionSpinCoefficient` — rotation physics.
- `totalDuration`, `fadeStart` — popup lifetime.
- The `CAEmitterCell` block in `Cat.init` — glitter density, size, lifetime, velocity.

## Requirements

- macOS 14+.
- `swiftc` from the Xcode command line tools.
- `mpg123` for audio (`brew install mpg123`).

## Attribution

Sounds are from [Pixabay](https://pixabay.com/sound-effects/search/cat%20meow/) (various users).

Shitty kitty drawings are by my dear friend [@fannyroessler](https://github.com/fannyroessler) - thanks, Fanny!

# License

MIT License. See [LICENSE](LICENSE).
