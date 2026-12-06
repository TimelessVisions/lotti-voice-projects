# Use assistants with Lotti on iPhone

### Install from Windows

1. On the fork’s **Actions → iPhone personal build** page, open a successful run and download the **Lotti-Memos-iPhone** artifact. To make a fresh build, use **Run workflow**. A hosted macOS machine compiles the release for a physical iPhone. Apple credentials stay out of the build.
2. Unzip the artifact on Windows. It contains `Lotti-Memos-unsigned.ipa` and its SHA-256 checksum. Follow AltStore Classic’s Windows instructions to install AltServer on the PC and AltStore on the iPhone, trust the PC, and enable Developer Mode as directed. Enter Apple credentials only in the local signing tool. [AltStore Windows installation](https://faq.altstore.io/altstore-classic/how-to-install-altstore-windows)
3. Transfer the IPA to Files on the iPhone. In **AltStore → My Apps**, tap **+** and choose the IPA with AltServer running on the PC. Open **Lotti Memos** and allow microphone access. A free personal Apple ID requires refreshing the app every seven days. This personal build omits remote push notifications. [AltStore app installation and refresh](https://faq.altstore.io/altstore-classic/your-altstore)

### Build on a Mac

On a Mac with Xcode, CocoaPods and the Flutter version in `.fvmrc`, run `fvm flutter pub get` and `fvm flutter build ios --simulator` from the repository. To install on your phone, open `ios/Runner.xcworkspace` and set the Runner bundle identifier and signing team to ones you control. The upstream target uses HealthKit and push notification entitlements. Use a provisioning profile that supports those capabilities, select your paired iPhone, and run Runner. The upstream App Store build has its own release cycle. [Flutter iOS setup](https://docs.flutter.dev/platform-integration/ios/setup)

## Send one memo

1. Record in Lotti, or choose **Add → Import voice memos** and select M4A recordings from Files. For recordings in Apple Voice Memos, first use its share menu to save them to Files.
2. Open a recording and use its transcription action. Once a transcript exists, open the memo’s **⋯ → Share memo with an assistant**.
3. Tap **ChatGPT**, **Claude**, **Muse** or **Instinct**. Lotti copies the latest nonempty transcript and opens that service. Paste and send when ready. The **Share** option opens the system share sheet for Messages, Shortcuts and other destinations. For Instinct, you can share directly to its existing Messages conversation.

These handoffs use the assistant account already available on the phone. On a compatible iPhone, a share-sheet shortcut accepting text can pass Shortcut Input to Apple’s **Use Model → ChatGPT** or to **Ask Claude**. Both routes also accept project context shared as text. Lotti’s own transcription and inference continue to use its configured providers, including your own server. When running your model on a computer, configure a URL reachable by the phone. [Apple Shortcuts](https://support.apple.com/guide/shortcuts/use-apple-intelligence-in-shortcuts-tpg3vrvwmclv/ios) · [Claude iOS App Intents](https://support.claude.com/en/articles/10263469-use-claude-app-intents-shortcuts-and-widgets-on-ios)

## Review a project with any of the four assistants

Projects is enabled on fresh installs of this fork. If you are using an earlier installation, turn on **Projects** under **Settings → Advanced Settings → Config Flags**.

Open **Projects → your project → ⋯ → Project assistant exchange**. Copy or share the project context. The assistant receives the title, description and visible linked tasks, with a revision and example reply. Ask for the desired change, copy its JSON reply, then choose **Paste assistant reply**. Review the old and proposed values and tap **Apply** or **Reject**. A fresh export is needed if the project or visible tasks have changed.

A proposal can update the project title and description. Linked tasks are reference material. Recordings and individual memo transcripts travel through the separate memo handoff.

## Connect a remote assistant

The optional relay serves **one project per database**. The iPhone publishes a snapshot and fetches suggestions. An authorized assistant can call `read_project` or `propose_project_edit`. Approved remote changes are published back to the relay. Publish again from the phone to share other local changes.

1. On a computer or server you control, install Node.js 24. From the checkout, run `node --test services/project-relay/server.test.mjs`.
2. Configure the service environment shown below. Generate the two secrets independently with a password manager. Keep them in the service environment or secret store.
3. Run `node services/project-relay/server.mjs`. It listens on loopback. For phone and cloud access, forward your HTTPS origin on port 443 to the listener and preserve the public Host header. Exact callback URLs come from the connector being authorized.
4. In **Project assistant exchange**, enter the relay origin and owner token, then choose **Publish project**. Enter the origin without the `/mcp` suffix.
5. Give the assistant client **https://your-host/mcp**. Approve its requested access on your relay’s sign-in page using the connection passphrase. Choose **Fetch proposals** in Lotti to review its edits.

| Service setting | Value |
| --- | --- |
| `LOTTI_RELAY_ORIGIN` | Public HTTPS origin, with no trailing slash. Defaults to the loopback origin for local testing. |
| `LOTTI_OWNER_KEY` | Random secret of at least 32 characters for the phone. |
| `LOTTI_CONNECTION_KEY` | A different random secret of at least 32 characters to authorize assistant access. Enter it on the relay’s consent page. |
| `LOTTI_REDIRECT_URIS` | Comma-separated list of exact OAuth callback URLs allowed to register. |
| `LOTTI_RELAY_DB` | A persistent, access-controlled SQLite path. Defaults to `lotti-project.sqlite` in the working directory. |
| `PORT` | Local listener port, default 4732. |

**ChatGPT** supports custom MCP servers on the web. Copy the exact callback shown on its MCP server management page into the relay allowlist. Full write actions depend on the workspace plan and permissions. On iPhone, use the portable share-and-paste path. [OpenAI custom connector support](https://help.openai.com/en/articles/12584461-connecting-custom-mcp-servers-in-chatgpt) · [OpenAI authentication guide](https://developers.openai.com/plugins/build/auth)

**Claude** accepts remote MCP connectors. Choose **OAuth → Automatic registration (DCR)**. Its documented callback is `https://claude.ai/api/mcp/auth_callback`. Anthropic’s servers need to reach the relay over HTTPS on port 443. [Claude connector setup](https://support.claude.com/en/articles/11175166-get-started-with-custom-connectors-using-remote-mcp)

**Meta Muse** supports asking Muse to create a custom connector. Supply the relay’s remote MCP address and the read/propose tool names. Account-level compatibility requires a live authorization check. [Meta custom connectors](https://www.meta.com/en-gb/help/superintelligence/1687253048996149/) · [Muse connector guidelines](https://platform.muse.ai/docs)

**Instinct** documents texting and calling. Share the project context to its conversation and paste the structured reply into Lotti. [Instinct](https://instinct.com/)

## Try the phone workflow

Record “Move the rehearsal to Friday,” import a second M4A, and transcribe the first memo. Hand it to one assistant and check that only the selected transcript appears. Share a sample project and ask the assistant to update its description to reflect Friday. Paste the reply, review the change, then try the same reply again after editing the project. The stale proposal should be ineligible to apply.
