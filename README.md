# Pocket Assistant

A personal voice AI for your iPhone that you use with earphones or AirPods.
It keeps listening with the screen locked and the phone in your pocket.

- **Ask anything.** Pause for about 1 second and the answer is spoken in your ears.
- **Say "record".** It beeps once and turns everything you say into a text note.
- **Say "end".** It beeps twice, saves the note and says "Note saved".
- **Local | Claude | Auto.** Local is the default: Gemma answers offline on the phone, with no account or key needed. Claude is optional; if you add an API key later, it answers online with web search.

You don't need a Mac. GitHub builds the app in the cloud, and you install it from Windows with **Sideloadly** using your free Apple ID.

---

## Part 1 — One-time setup on Windows

You need:

1. **A GitHub account** (free): <https://github.com/signup>
2. **An Apple ID.** Your normal one works. Many people use a spare Apple ID for sideloading, which is a sensible choice.
3. **iTunes and iCloud for Windows.** Sideloadly needs them to talk to the iPhone. Get the versions **from Apple's website, not the Microsoft Store**:
   - iTunes: <https://www.apple.com/itunes/download/win64>
   - iCloud: <https://support.apple.com/en-us/103232>
   Sideloadly shows a warning if the wrong version is installed.
4. **Sideloadly**: <https://sideloadly.io> › *Download for Windows*. Install it.
5. **A USB cable** for your iPhone.

You don't need a Claude API key. The app uses the offline AI (Gemma) by default.

---

## Part 2 — The app's ID (already done, nothing to do)

Every iPhone app has an internal ID, like a name tag that iOS uses to tell apps apart. This one is already set to `com.pocketai7342.pocketassistant` in `project.yml`.

Don't change it later: iOS would treat it as a different app, and your notes would stay with the old one.

---

## Part 3 — Put the code on GitHub

1. Go to <https://github.com/new>.
2. **Repository name:** `PocketAssistant`.
3. Choose **Public** or **Private**:
   - **Public:** cloud builds are **free and unlimited**. Anyone can see the code, but no secrets are in it.
   - **Private:** builds use your free monthly minutes. macOS minutes count 10×, so you get roughly 5–10 builds a month on the free plan.
4. Leave everything else unticked and click **Create repository**.
5. On the next page, click the link **"uploading an existing file"**.
6. Open the `PocketAssistant` folder on your PC. Select **everything inside it**: `.github`, `Config`, `PocketAssistant`, `project.yml`, `project-gemma.yml`, `README.md` and `.gitignore`. Drag them all into the browser window.
   - Make sure the **`.github`** folder is included. It holds the build instructions.
7. Scroll down and click **Commit changes**.

> Prefer an app? **GitHub Desktop** (<https://desktop.github.com>) works too: *File › Add local repository*, then *Publish repository*. Later changes are just *Commit* and *Push*.

---

## Part 4 — Build the app in the cloud (Stage 1)

Uploading to the `main` branch starts the build automatically.

1. In your repository, click the **Actions** tab.
   - If GitHub asks, click **"I understand my workflows, go ahead and enable them"**. Then open *Build Pocket Assistant (unsigned IPA)* › **Run workflow** › **Run workflow**.
2. Click the running build to watch it. **Stage 1 takes about 5–10 minutes.**
3. A green tick ✅ means it worked. A red cross ❌ means it failed; see *Troubleshooting*.
4. On the finished run's page, scroll to **Artifacts** and click **PocketAssistant-ipa** to download a `.zip`.
5. Right-click the `.zip` › **Extract All**. Inside is **`PocketAssistant.ipa`**. That's the app.

---

## Part 5 — Install on your iPhone with Sideloadly

1. Plug the iPhone into the PC with the cable. Unlock it. If it asks **"Trust This Computer?"**, tap **Trust** and enter your passcode.
2. Open **Sideloadly**. Your iPhone should appear in the **iDevice** box.
3. Drag **`PocketAssistant.ipa`** onto the IPA icon in Sideloadly.
4. In **Apple account**, type your Apple ID email.
5. Click **Start**. Type your Apple ID password and the 2-factor code when Sideloadly asks. You type them yourself; they go to Apple.
6. Wait for **"Done"**.

### Turn on Developer Mode (iOS 16 and newer, one time only)

1. On the iPhone: **Settings › Privacy & Security**. Scroll to the bottom and tap **Developer Mode**.
   - The option only appears after you've tried to install a sideloaded app, which you just did.
2. Switch it **on** and tap **Restart**.
3. After the restart, tap **Turn On** in the pop-up and enter your passcode.

### Trust the app (one time per Apple ID)

1. **Settings › General › VPN & Device Management**.
2. Under *Developer App*, tap your Apple ID email.
3. Tap **Trust "…"** and then **Trust** again.

Now open **Pocket Assistant** from the home screen.

---

## Part 6 — First launch

No key or account is needed. The app starts in **Local** mode (the offline AI).

1. Go to the **Assistant** tab and tap the big **AI is OFF** switch.
2. Allow **Microphone** and **Speech Recognition** when asked.
3. You'll hear **"Hi, I'm listening."** Put the phone in your pocket and talk.

**With the Stage 1 build, only notes work.** Stage 1 has no offline AI yet, so "record" and "end" work but questions don't. The app says so when you switch it on, and a hint shows on the home screen. Questions start working after Part 7 (Stage 2 plus the Gemma download).

| Say this | What happens |
|---|---|
| any question | The answer is spoken in your earphones (debug line: time to first word and which AI answered) |
| "record" / "start recording" / "record this" / "take a note" | 1 beep, then everything you say becomes a note |
| "end" / "end recording" / "stop recording" (as the **last words**, then pause) | 2 beeps, note saved, "Note saved" |

- **Only the big switch turns the AI off.** Calls, Siri or unplugging earphones pause it, and it resumes by itself.
- **"Stop talking"** cuts an answer short.
- **You can type** a question in the box instead of speaking.
- **Your notes** are in the **Notes** tab. They're also in the iPhone **Files** app under *On My iPhone › Pocket Assistant › Notes*.
- **Languages.** The voice commands are English words. In other languages, say the English words "record" and "end".

---

## Part 7 — Stage 2: add the offline AI (Gemma)

Do this **after Stage 1 built successfully and works on your phone.**

1. On GitHub, open `.github/workflows/build.yml` and click the ✏️ pencil icon.
2. Change `ENABLE_GEMMA: "false"` to **`ENABLE_GEMMA: "true"`**. Click **Commit changes**.
   - If it already says `"true"` (newer copies of this project do), skip this step.
3. A new build starts. **The first Stage 2 build takes about 25–45 minutes** because it compiles Apple's MLX machine-learning library. Later builds are faster thanks to caching.
   - You can also start a one-off Stage 2 build from **Actions › Run workflow › gemma: yes** without editing the file.
4. Download the new `.ipa` and install it with Sideloadly exactly as before. Your notes are kept.
5. In the app: **Settings › Offline AI › Download offline AI (Gemma)**. **Use Wi-Fi.** It's **3.6 GB** for the recommended version and **4.3 GB** for QAT. Keep the app open until it finishes.
6. Leave the home screen on **Local** (the default). The orb shows *Loading offline AI…* for a few seconds the first time. After that, questions work without any internet or key.

### Which iPhones can run Gemma?

Gemma 4 E2B needs about 3 GB of free memory.

| iPhone | Memory | Gemma |
|---|---|---|
| iPhone 15 Pro / Pro Max, all iPhone 16 models, iPhone 17 models | 8 GB or more | ✅ Recommended |
| iPhone 15 / 15 Plus, iPhone 14 Pro / Pro Max | 6 GB | ⚠️ May fail to load or be closed by iOS |
| iPhone 14 / 13 / 12 and older | 4–6 GB | ❌ Not recommended. Notes still work; for questions you'd need a Claude key (Part 8) |

If memory is too low, the app tells you instead of crashing. Close other apps and try again. The **recommended 4-bit** model is smaller than **QAT**, so it fits more phones.

### Important limits of the offline AI

- **Questions don't work with the screen locked.** iOS doesn't let apps use the graphics chip (GPU) in the background, and Gemma needs the GPU. With the screen locked:
  - Listening and notes ("record" / "end") keep working normally.
  - If you ask a question, the app says *"The offline AI can't run while the screen is locked…"*.
  - An answer already in progress stops when the screen locks.
  - **For questions with the phone in your pocket**, keep the screen on. One way: iPhone Settings › Display & Brightness › Auto-Lock › Never, then put the phone in your pocket unlocked.
  - If you add a Claude key later (Part 8), **Auto** mode answers with Claude while the screen is locked and you're online.
- **No "increased memory" entitlement.** That iOS setting lets an app use more memory. It isn't included because:
  - The cloud build is **unsigned**, so it can't carry entitlements.
  - Sideloadly with a free Apple ID doesn't add this one.
  - The app checks free memory before loading instead.
- **Answers may be out of date.** Gemma has no internet. It tells you when it's answering offline about companies or recent events.

---

## Part 8 — Optional, later: add a Claude API key

You don't need this. If you want online answers with up-to-date web search later:

1. Create a key at <https://console.anthropic.com> › *API Keys* › *Create key*, and add a little credit under *Billing*.
2. In the app: **Settings › Claude (optional, online)**. Paste the key and tap **Save key**. It's stored in the iPhone Keychain.
3. Pick a mode on the home screen:
   - **Claude** — always online.
   - **Auto** — Claude when you're online, Gemma when you're not.
   - **Local** — stays offline.

No rebuild or reinstall is needed.

---

## Part 9 — Re-install every 7 days (free Apple ID limit)

Apps installed with a free Apple ID **stop opening after 7 days**. When that happens, nothing is lost:

1. Plug in the iPhone, open Sideloadly, drag in the same `.ipa` and press **Start** again.
2. Installing over the top **keeps your notes, settings and the downloaded Gemma model**. Keep the same bundle ID and the same Apple ID.
   - **Never delete the app** to reinstall. Deleting it deletes your notes and the model.
3. Optional: Sideloadly has **automatic refresh**. Enable "Automatic Refresh" in Sideloadly's advanced options, turn on Wi-Fi sync for the iPhone in iTunes, and leave the PC on. It then re-signs the app in the background.

Free Apple ID rules: at most **3 sideloaded apps** at once, and **10 new app IDs per week**.

---

## Troubleshooting

**The GitHub Actions build failed (red ❌)**
- Open the failed run and click the red step.
- Error lines are listed at the bottom. A `build-log` file is also attached under *Artifacts*.
- *"xcodegen: command not found"* or *"Couldn't find project.yml"*: the files weren't uploaded at the top level of the repository. `project.yml` must be visible on the repository's main page, not inside a sub-folder.
- *Nothing happens on the Actions tab*: the `.github` folder is missing. Upload it again, including `.github/workflows/build.yml`.
- *Stage 2 fails while resolving packages*: run it again. GitHub occasionally has network hiccups.
- *Stage 2 fails with `metal` / `MetalToolchain` errors*: run it again. The workflow downloads that component each time.
- *Stage 2 fails with Swift errors in `GemmaEngine.swift`*: the MLX library may have changed. Set `ENABLE_GEMMA` back to `"false"`; Stage 1 keeps working. Then send the error lines to whoever maintains your copy.

**"Untrusted Developer" or the app won't open**
- Do the *Trust the app* steps in Part 5.
- If the app opened before and stopped, the 7 days are up. Re-install (Part 9).

**"Developer Mode required"**
- Settings › Privacy & Security › Developer Mode › On › Restart (Part 5).

**Sideloadly errors**
- *"iTunes not installed"* or the iPhone isn't detected: install iTunes and iCloud **from apple.com**, not the Microsoft Store. Re-plug the cable, unlock the phone and tap *Trust*.
- *"Maximum number of apps"* / *"App ID limit"*: free Apple IDs allow 3 sideloaded apps and 10 app IDs per week. Remove another sideloaded app, wait a few days, or use a different Apple ID.
- Login problems: make sure 2-factor authentication works for the Apple ID. Try again after a few minutes.

**Microphone or speech recognition "permission denied"**
- iPhone **Settings › Pocket Assistant** › turn on **Microphone** and **Speech Recognition**.
- Then turn the AI switch off and on.

**It stops listening in the background or in my pocket**
- Make sure the big switch says **AI is ON** before locking the phone.
- Don't force-close the app by swiping it away.
- **Low Power Mode** can make iOS stricter. Turn it off if listening stops.
- After a phone call or Siri, it resumes within a few seconds. If not, open the app once and it restarts.
- Bluetooth earphones: if the mic switches to the phone, unplug or reconnect the earphones and it follows the new route.

**Notes have wrong, missing or repeated words**
- Settings › Voice › make sure **Most accurate speech recognition** is **on**. When you're online, Apple's servers turn your voice into text, which is much more accurate than the phone's own recogniser.
- Check that **Language** matches how you speak. *English (India)* is usually best for Indian-accented English.
- Speak at a normal pace. Earphones with a good microphone, like AirPods, help a lot in noisy places.
- To finish, say "end" as the last word and then **pause**, or tap **End**. Both keep everything you said.

**It cuts me off or waits too long**
- Settings › *Pause before answering*. Raise it (for example 1.5 s) if it cuts you off, or lower it for faster answers.

**It answers "I can only take notes"**
- *"…isn't in this version of the app yet"*: you're on the Stage 1 build. Do Part 7.
- *"…isn't downloaded yet"*: Settings › *Download offline AI (Gemma)*.
- *"Claude mode needs an API key"*: switch the home screen back to **Local**.

**Claude errors (only if you added a key, Part 8)**
- *"API key rejected"*: paste the key again in Settings. Check it in console.anthropic.com.
- *"Out of credit"*: add credit in the Claude console under Billing.
- *"No internet. Switch to Local or Auto mode."*: you're in Claude mode without a connection.

**Gemma won't download**
- Use Wi-Fi and keep the app open.
- Free up storage: the download needs the model size plus about 0.3 GB.
- If it stops halfway, tap *Try again*. Files that already finished are kept.

**Gemma won't load**
- *"Not enough free memory"*: close other apps, restart the phone, or switch to the smaller **recommended 4-bit** model in Settings. See the iPhone table above.
- *"Couldn't load"*: Settings › *Delete offline AI*, then download it again.
- Only Stage 2 builds include Gemma. On Stage 1, the app says the offline AI isn't in this version yet.

---

## For the curious: how it's built

| File | What it does |
|---|---|
| `project.yml` / `project-gemma.yml` | XcodeGen recipes for Stage 1 and Stage 2 (Stage 2 adds the MLX Swift packages) |
| `.github/workflows/build.yml` | Cloud build on a macOS 26 runner with Xcode 26; produces the unsigned `PocketAssistant.ipa` |
| `Audio/SpeechListener.swift` | Microphone + on-device speech recognition; splits phrases at pauses; restarts recognition every ~50 s without losing words |
| `Audio/Speaker.swift` | Speaks sentence by sentence (speech starts as soon as the first sentence arrives) |
| `Audio/Beeper.swift` | Beeps and the thinking tick, generated as sine tones in code |
| `Audio/AudioSessionManager.swift` | Earphone/AirPods audio setup, interruptions and route changes |
| `AI/AIEngine.swift` | The `AIEngine` protocol shared by both AIs |
| `AI/ClaudeEngine.swift` | Claude Messages API with streaming and the web search tool |
| `AI/GemmaEngine.swift` | Gemma 4 E2B on the iPhone GPU with MLX Swift (a stub in Stage 1) |
| `AI/AIRouter.swift` | Claude / Local / Auto switching and connection monitoring |
| `AI/ModelDownloader.swift` | Downloads Gemma from Hugging Face into Application Support (not backed up to iCloud) |
| `AI/Prompts.swift` | System prompts, including your 10 most recent notes (fewer and shorter for Gemma) |
| `Core/AssistantController.swift` | The state machine: Off → Listening → Thinking → Speaking / Recording |
| `Core/CommandParser.swift` | Detects "record" and "end" |
| `Notes/NotesStore.swift` | Notes saved as JSON in Documents/Notes |
| `Views/` | Home, Notes and Settings screens (light and dark mode) |

Technical notes:
- **Claude settings:**
  - Uses `anthropic-version: 2023-06-01` and the `web_search_20250305` server tool, limited to 2 searches per answer.
  - Haiku runs with thinking off and `effort: low` for speed.
  - If an optional setting is ever rejected, the app retries automatically without it.
- **Gemma:**
  - Uses `mlx-swift-lm` 3.33.x, which supports the Gemma 4 architecture.
  - Model files: `mlx-community/gemma-4-e2b-it-4bit` (default) or `mlx-community/gemma-4-E2B-it-qat-4bit`.
  - Answers are capped at 200 tokens with temperature 0.6. History is trimmed to fit about 4K tokens.
