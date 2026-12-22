<p align="center">
  <img src="apps/mac/art/og.png" alt="andrew dictate. escape the keyboard. dictation for talking to your agents. meeting transcripts your agents can read. free. fast. local." />
</p>

a mac app. it's alpha. the words and the formatting aren't always right, and [they get better over time](https://dictate.jass.gg/changelog).

## this fork

[the original](https://github.com/jassuwu/andrew-dictate) plus meetings filed by task. the rest of this page is the original's, and its brew install and updates give you the original, not this.

- **tasks:** settings › meetings › *your tasks are in*. pick the folder your task folders are in. a meeting recorded for a task is saved in its `context/meetings/`, and history groups meetings by task.
- **context.md:** settings › meetings › *after a meeting is saved, run*. pick `apps/mac/Tools/task-context/update-context`. it [has claude read each transcript](apps/mac/Tools/task-context/README.md) and keeps the decisions, asks and to-dos in the task's `context/context.md`.
- **updates:** off, so the original cannot replace this one.

### build and install

no xcode needed, only the command line tools (`xcode-select --install`). from the repo:

```sh
cd apps/mac
./signing-setup.sh
./build-local.sh
ditto ".build-local/Andrew Dictate.app" "/Applications/Andrew Dictate.app"
open "/Applications/Andrew Dictate.app"
```

- `./signing-setup.sh` makes a certificate of your own, once. every build is signed with it, so macOS keeps the mic and accessibility permissions from one build to the next. it lives in `~/.andrew-dictate-signing`: back that folder up, because a new one means granting the permissions again.
- `./build-local.sh` builds the app into `apps/mac/.build-local`. the first build takes several minutes.
- `ditto` copies it into applications with its signature intact.
- `open` starts it. setup asks for the permissions, then it lives in the menu bar.

a build made on your mac is never marked as downloaded, so it needs no `xattr`. two things differ from the original's xcode build: the images are loose files rather than an asset catalog, and controls the app does not colour itself use your system accent instead of gold.

to update: change the code, run `./build-local.sh`, quit the app from its badge, then `ditto` and `open` again.

## dictate

hold `fn`, talk, let go. the text lands where your cursor is, in any app. double-tap `fn` to talk hands-free, and `esc` throws it away. a dictionary fixes a word it keeps mishearing. if your keyboard eats `fn`, pick another key in settings. english, or 25 languages.

<p align="center">
  <img src="apps/mac/art/demo-dictate.gif" width="760" alt="a prompt is typed into an agent and deleted. then fn is held, the same prompt is said, and when the key comes up it lands in the prompt box and the agent starts on it." />
</p>

## meetings

press record in the menu bar, or say yes when the app asks at the start of a call. it never starts by itself. your mic is you, and whatever the mac plays is them. press stop and you get one markdown file with the speakers split out, in english by default. point your agent at the folder. settings can run a script of yours after each meeting is saved.

<p align="center">
  <img src="apps/mac/art/demo-meeting.gif" width="760" alt="a zoom call. the app asks to record it, and after the hang-up the call becomes a markdown file. later the agent is asked what was agreed, reads the file, and quotes the line." />
</p>

## install

```sh
brew install --cask jassuwu/tap/andrew-dictate
```

apple silicon, macOS 26. i'm broke, so i didn't pay apple $99 to sign this. run this once:

```sh
xattr -dr com.apple.quarantine "/Applications/Andrew Dictate.app"
open "/Applications/Andrew Dictate.app"
```

there's no dock icon. it lives in the menu bar as the gold badge. setup asks which jobs you want: dictation (~460 mb), and meetings (~2.9 gb) if you tick it.

no brew? get the dmg from [releases](https://github.com/jassuwu/andrew-dictate/releases). when macOS refuses to open it, click `open anyway` in system settings › privacy & security.

## update

the menu says when there's a new version. if you installed with brew, a click on it updates the app. or:

```sh
brew upgrade --cask jassuwu/tap/andrew-dictate
```

to know, the app sends its version to dictate.jass.gg once a day, and nothing else. settings › general turns that off.

## credits

[FluidAudio](https://github.com/FluidInference/FluidAudio) apache-2.0 · [parakeet](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2) cc-by-4.0 · [WhisperKit](https://github.com/argmaxinc/WhisperKit) mit · [whisper](https://github.com/openai/whisper) mit · [whistle](https://huggingface.co/Cactus-Compute/whistle) apache-2.0 · [silero vad](https://github.com/snakers4/silero-vad) mit

[mit](https://github.com/jassuwu/andrew-dictate/blob/main/LICENSE), so fork it if you want it different. made by [jass](https://jass.gg).
