## 0.14.1

dictation on macOS 27.3: a macbook's built-in mic is heard again.

- on macOS 27.3 the built-in mic comes as three channels, which the audio converter turned into silence, so every take ended "No sound from MacBook Pro Microphone". muninn now mixes the channels itself first.

## 0.14.0

the first muninn: the same dictation and meetings, under a new name and a raven, with meetings filed by task.

- parakeet ultra is the speech model for dictation and meetings: more accurate in english than parakeet v2, and one ~600 mb download where meetings needed whisper's 2.9 gb.
- ink and bone: a raven for the icon and the menu bar, and bone in place of gold everywhere the app lights up.

- a meeting can be recorded for a task, or filed under one later. its transcript goes to the task's `context/meetings/`, and history groups meetings by task.
- `Tools/task-context/update-context`, picked as the hook, keeps the task's `context/context.md` up to date with each meeting's decisions, asks and to-dos.
- pasting no longer freezes on an app that does not answer, and a clipboard with a format nobody can read is put back whole.
- meetings are read a block at a time, not held in memory whole.
- no update check: the app is rebuilt to update.
- signed with a certificate of your own, and built without xcode (`build-local.sh`).
