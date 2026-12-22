<p align="center"><img src="apps/mac/art/icon_256.png" width="160" alt="muninn, a brush-drawn raven in ink on bone"></p>

<h1 align="center">muninn</h1>

a mac menu bar app for talking to your computer, and for remembering what was said. named after one of odin's two ravens: muninn, *memory*, who flies over the world each day and comes back to tell him what happened.

everything runs on your mac: the speech model (parakeet ultra, ~600 mb, shared by both jobs) is downloaded once, and nothing you say leaves the machine.

## dictate

hold `fn`, talk, let go. the text lands where your cursor is, in any app. double-tap `fn` to talk hands-free, and `esc` throws it away. a dictionary fixes a word it keeps mishearing. if your keyboard eats `fn`, pick another key in settings. english, or 25 languages.

## meetings

press record in the menu bar, or say yes when the app asks at the start of a call. it never starts by itself. your mic is you, and whatever the mac plays is them. press stop and you get one markdown file with the speakers split out.

- **tasks:** settings › meetings › *your tasks are in*. pick the folder your task folders are in. a meeting recorded for a task is saved in its `context/meetings/`, and history groups meetings by task.
- **context.md:** settings › meetings › *after a meeting is saved, run*. pick `apps/mac/Tools/task-context/update-context`. it [has claude read each transcript](apps/mac/Tools/task-context/README.md) and keeps the decisions, asks and to-dos in the task's `context/context.md`.

## build and install

apple silicon, macOS 26. no xcode needed, only the command line tools (`xcode-select --install`). from the repo:

```sh
cd apps/mac
./signing-setup.sh
./build-local.sh
ditto ".build-local/Muninn.app" "/Applications/Muninn.app"
open "/Applications/Muninn.app"
```

- `./signing-setup.sh` makes a certificate of your own, once. every build is signed with it, so macOS keeps the mic and accessibility permissions from one build to the next. it lives in `~/.muninn-signing`: back that folder up, because a new one means granting the permissions again.
- `./build-local.sh` builds the app into `apps/mac/.build-local`. the first build takes several minutes.
- `ditto` copies it into applications with its signature intact.
- `open` starts it. setup asks for the permissions and which jobs you want: dictation and meetings, which share one ~600 mb model (parakeet ultra), so ticking meetings costs nothing more to download. then it lives in the menu bar. `Open Muninn` in its menu, or opening the app again, brings up its window, and muninn sits in the dock only while that is open.

a build made on your mac is never marked as downloaded, so it needs no `xattr`. two things differ from an xcode build: the images are loose files rather than an asset catalog, and controls the app does not colour itself use your system accent.

to update: change the code, run `./build-local.sh`, quit the app from the menu bar, then `ditto` and `open` again. the app never checks for updates on its own.

### on another mac

```sh
brew tap nishanth-gobi/tap
brew trust nishanth-gobi/tap
brew install --cask muninn
xattr -dr com.apple.quarantine "/Applications/Muninn.app"
open "/Applications/Muninn.app"
```

any apple silicon mac on macOS 26. every release is built, tested and signed by github with the same certificate as your own builds, then the [tap](https://github.com/Nishanth-Gobi/homebrew-tap) is bumped to it. homebrew loads nothing from a tap you have not trusted, hence `brew trust`, once per mac. the app is not notarized, so `xattr` clears the downloaded mark once; without it macOS asks you to allow it under privacy & security. `brew upgrade --cask muninn` updates it, and the permissions carry over because the signer stays the same.

to build there instead, the steps above work too: copy `~/.muninn-signing` across first if you want every mac to sign with the same certificate.

## credits

the raven is drawn for muninn, in `apps/mac/art/logo.svg`, with a cut for the menu bar in `logo-small.svg`.

muninn began as a fork of [andrew dictate](https://github.com/jassuwu/andrew-dictate), [mit](LICENSE).

[FluidAudio](https://github.com/FluidInference/FluidAudio) apache-2.0 · [parakeet](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2) cc-by-4.0 · [parakeet ultra](https://huggingface.co/moondream/parakeet-ultra) cc-by-4.0 · [WhisperKit](https://github.com/argmaxinc/WhisperKit) mit · [whisper](https://github.com/openai/whisper) mit · [whistle](https://huggingface.co/Cactus-Compute/whistle) apache-2.0 · [silero vad](https://github.com/snakers4/silero-vad) mit
