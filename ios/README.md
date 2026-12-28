# Brief4you for iPhone (Xcode project: Brief4you)

A native SwiftUI version of the **My Links** web app, plus a **Share Extension**.
- **The app**: sign in with Google and see your saved videos with their AI analysis (summary, main insights, conclusion, …). You can also add and delete links, group videos into **Projects**, choose your language (English or French) on the **Profile** page and, if you're an admin, edit the analysis prompts on the **Prompts** page.
- **The share extension**: in YouTube, tap **Share**, then **Brief4you**. The video is saved immediately while the AI analysis runs in the background (`analyze_in_background: true`). You can see that the analysis is ongoing, pick one or more projects, toggle **Add to podcasts to be created** (podcast queue), and tap **Done / OK** right away without waiting for analysis to finish.

The whole interface, including the share sheet, follows the language chosen in **Profile**, not the iPhone's language. The server also uses it as the language of new analyses.

## Contents
- `Brief4you/`: the main app.
  - `Brief4youApp.swift`: app entry point.
  - `AppModel.swift`: sign-in (Google, through the server's `/mobile-login` page), profile and language. Also includes `LibraryModel.swift`, `ProjectsModel.swift` and `PromptsModel.swift`.
  - `Media.swift`: video chapters and library display settings (server calls and models). `YouTubePlayer.swift`: YouTube's official embedded player.
  - `Views/`: the screens: `SignInView`, `MainView` (header and tabs), `AboutSheet` (About popup from the profile menu), `LibraryView`, `AnalysisBlock`, `ProjectsView`, `ProjectSummaryCard`, `PodcastView`, `PromptsView`, `ProfileView`, `VideoPlayerScreen`, `PDFViewerScreen`, `MediaThumbnail`.
  - `Info.plist`: registers the `linksapp://` address that the sign-in page returns to.
- `ShareExtension/`: the share extension (`ShareView.swift` is the screen, `ShareViewController.swift` hosts it).
- `Shared/`: code and texts used by **both** the app and the extension.
  - `Config.swift`: **your server address (edit this once)**.
  - `LinksAPI.swift`: every call to the server.
  - `AppGroup.swift`: what the app and the extension share. This covers the login token (kept in the keychain), the chosen language and `L()`, which translates a text.
  - `Models.swift`: links, analyses, projects, prompts and the user profile.
  - `ProjectChecklist.swift`: the project tick list and "New project" field used by the app and the share sheet.
  - `Theme.swift`: the web app's colours, cards, buttons and badges.
  - `MarkdownText.swift`: displays the analysis text (paragraphs, lists, bold, italic, links).
  - `Localizable.xcstrings`: every text in English and French.
- `Tests/`: automated tests (see [Tests](#tests)). Not part of `Brief4you.xcodeproj`.
- The folders are *synchronized* in Xcode, so a new `.swift` file put in one of them is compiled automatically.

## How to run it
1. Double-click **`Brief4you.xcodeproj`** to open it in Xcode.
2. **Set your Team on both targets.** In the project navigator, select the blue *Brief4you* project:
   - Under **Targets → Brief4you → Signing & Capabilities**, choose your **Team**.
   - Do the same for **Targets → ShareExtension**.
   - If Xcode reports that the bundle identifier is taken, change `com.example999` to something unique, such as `com.yourname`. Use the same prefix on both targets, so the extension's ID stays `<app id>.ShareExtension`.
3. **App Group (shared login).** Both targets have the **App Groups** capability with `group.com.example999.MyTestApp`. It lets the share extension use the login of the app. If you changed the bundle prefix, rename the group the same way:
   - in both `.entitlements` files;
   - in `Shared/AppGroup.swift` (`AppGroup.id`).

   Xcode registers the group automatically when you build for your iPhone. If it can't, add it in **Signing & Capabilities → App Groups**. Some free Personal Teams don't allow App Groups; in that case the extension asks you to sign in.
4. **Set your server in `Shared/Config.swift`** (see the next section).
5. Connect your iPhone, select it as the run destination, choose the **Brief4you** scheme, and press **Run** (⌘R).
   - The first time, you may need to trust the developer on your iPhone: **Settings → General → VPN & Device Management**. You may also need to turn on **Developer Mode**.
6. Open **Brief4you** and tap **Sign in with Google**. iOS asks whether the app may use the server to sign in: tap **Continue**. New users get an account automatically.
7. Open **YouTube**, play a video, and tap **Share**. Scroll the row of app icons to the end, tap **More**, turn on **Brief4you**, and optionally drag it to the top. Then tap **Brief4you**.

## Connect it to your server (Config.swift)
Open `Shared/Config.swift`:

```swift
static let baseURL = "https://YOUR-APP.onrender.com"   // your Render URL, no slash at the end
static let apiKey  = "PASTE-YOUR-API-KEY-HERE"          // temporary, see below
```

- **baseURL**: the address Render shows for your service, such as `https://my-links.onrender.com`. To check it, open `<baseURL>/health` in Safari. It should show `{"status":"ok"}`.
- **Sign-in**: after you sign in with Google, the app stores a personal token in the iPhone's keychain and sends it with every request (`Authorization: Bearer …`). The share extension reads the same token. If you sign out, it shows **Open Brief4you to sign in**.
- **apiKey (temporary)**: the old shared key, sent in the `X-API-Key` header only when nobody has signed in. It will be removed once the server only accepts sign-in tokens.

Run the app again from Xcode after editing, so the iPhone gets the new values.

### Testing with a local server (simulator)
In Debug builds you can point the app at another server without editing `Config.swift`. Go to **Product → Scheme → Edit Scheme → Run → Arguments** and add the launch argument `-apiBaseURL http://127.0.0.1:8765`. The share extension uses the same address. Remove the argument to go back to `Config.swift`.

### What you'll see when sharing
- **AI analysis in progress…** (for YouTube links) with a seconds counter: the video is saved immediately (`POST /api/links` with `analyze_in_background: true`) while the server gets the transcript and runs Gemini in the background. You can immediately select projects, toggle **Add to podcasts to be created**, and tap **Done / OK** to close without waiting. If you stay on the share sheet, it polls every 2 seconds and shows the analysis cards as soon as they're ready.
- **Saved ✓ followed by the analysis**: one card per section (for example *Summary*, *Main insights*, *Conclusion*). The sections come from the prompts configured on the server, so their number and titles can change. Scroll to read them all.
- **Already in your library ✓**: you had saved this video before; its analysis is shown again.
- **Saved ✓** only: the link is saved but wasn't analyzed (not a YouTube video, or an older server without analysis). The video title appears if the server found one.
- **Saved, but analysis failed: …** with a **Retry analysis** button: the link is saved, but the transcript or the analysis failed (for example, the video has no captions). Tap **Retry analysis** to try again.
- **An error with a Retry button**: the link could not be saved. For example:
  - *Your session has expired*: open Brief4you and sign in again.
  - *Can't reach the server*: the server may be down or still starting. Tap **Retry**.
  - *The server address … isn't valid*: check `baseURL` in `Shared/Config.swift`.

## Watching videos and reading PDFs
- Tap the **play icon** on a video (in **Links** or inside a project) to watch it in the app with YouTube's official player. If the owner doesn't allow it in other apps, you get **Open in YouTube** instead.
- Under the player, **Chapters**: tap one to jump to that moment. They come **from the creator** (the video description) when there are some, otherwise they are made **by AI** from the transcript (labelled *AI chapters*; times may be approximate). The first time, preparing them can take up to 30 seconds; after that they're saved. If it fails, tap **Retry**.
- Tap the icon on a PDF to read it in the app. The file is downloaded from your private storage with your sign-in; it is never public.
- **List / Thumbnails / Gallery** above your links picks how they look. Your choice is remembered on this iPhone. Admins set the default view and picture sizes in **Prompts** > **Library display**.
- In the share sheet, a hint reminds you to open Brief4you to watch the video with chapters (iOS doesn't let a share sheet open the app by itself).

## Projects
A project is a named group of your saved videos, for example *Climate talks* or *Watch later*. Projects are private to your account.
- **Projects** tab: create a project, open it to see its videos, rename it, add or remove videos, or delete it. Deleting a project never deletes the videos: they stay in **Links**.
- A video can be in no project, one, or several. In **Links**, each video shows its projects; tap **Edit projects** (or **Add to a project**) to change them.
- **Project summary**: tap **Generate summary** to get one combined summary written from the analyses of the project's videos, in your profile language. It is only created or refreshed when you ask. **Last refreshed** shows when it was written. When videos are added, removed or re-analysed afterwards, it shows **Needs update**: tap **Update summary** to rewrite it.
- **Share sheet**: under the video, tick the projects to add it to (or create one), then tap **Add to project**. Sharing only adds: projects the video is already in stay ticked and are never removed. With several projects ticked, the video is added to all of them or, if one was deleted meanwhile, to none (you're asked to check your choice). Leave everything unticked to just save the video.

## Version number
The app shows its version in the **About** sheet (from the user icon menu, with the long Brief4you wordmark logo and pitch text) and in the **Profile** tab's **About** card, for example **Version 1.3.2 (build 12)**. Compare it with the table below to know which build is installed on your iPhone. The sign-in screen and the share sheet show it too.

The **About** card also shows the **server** version and its Git revision, for example *Version 1.0.0 · revision 45f849a*, read from the server's `/api/version` (no sign-in needed). Compare the revision with the latest commit of `Jackkk/brief4you` on GitHub to know which code Render is running. If the server runs an older version without this endpoint, the card says *Version not available (older server)*. If it can't be reached, it says so and offers **Check again**.
- **Version** (`MARKETING_VERSION`, e.g. 1.1): change it when the app gets new features.
- **Build** (`CURRENT_PROJECT_VERSION`, e.g. 2): add 1 every time you install a new build on a device (or upload it to TestFlight).

To change them: in Xcode, select the **Brief4you** project, then the **Brief4you** target > **General** > **Identity**. They are set at project level, so the share extension always has the same numbers. Keep `Tests/project.yml` in sync. The app number doesn't come from Git: it only changes when you change it.

| Version (build) | What's new |
|---|---|
| 1.0 (1) | Links, projects, podcasts, share extension |
| 1.1 (2) | PDF documents (import from iPhone or web address), app and server versions in Profile |
| 1.2 (3) | Video player with chapters (creator or AI), PDF viewer, video thumbnails, list / thumbnails / gallery views |
| 1.2 (4) | App renamed **Brief4you** (home screen, share sheet and texts) |
| 1.2 (5) | New Brief4you app icon |
| 1.3.2 (12) | Non-blocking Share Extension with background AI analysis (`analyze_in_background`), **Add to podcasts to be created** queue in Share Extension & Podcast tab, and **About** popup from the user icon menu |

## Tests
The tests use their own Xcode project, generated by [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`). They run on a copy in `/tmp` and never read or change your API key.
- `Tests/run-tests.sh [simulator-id]`: unit tests and UI tests (projects, share sheet, French) against a **mock server** (`Tests/mock/`, port 8766). Screenshots are saved in `/tmp/brief4you-tests/screenshots`.
- `Tests/run-real-backend-check.sh [path-to-brief4you-root] [simulator-id]`: runs the app's server calls against the **real Brief4you backend** (`../backend`), started locally on a throwaway SQLite database, with no Google, Gemini or TranscriptAPI keys and a temporary key. It needs the repo's `.venv`.
- To save time, run only what you changed: `ONLY_TESTING="UITests/MediaUITests" Tests/run-tests.sh` (a class, or `UITests/MediaUITests/test2_AIChaptersMadeOnFirstView` for one test), or `REAL_ONLY_TESTING="-only-testing:UnitTests/RealBackendTests/testMediaAgainstRealBackend"` for the real-backend check. Some UI tests reuse what earlier tests in the same class created (for example `PDFUITests` test 4), so run those with their class.

## Debugging the extension
In Xcode, pick the **ShareExtension** scheme (Xcode creates it automatically) and press Run. When Xcode asks which app to launch, choose **YouTube**. You can then set breakpoints in `ShareView.swift`.

## If it says "No URL found"
The extension checks every format the other app sends: links, plain text, rich text, and raw data. It uses the first `http(s)` link it finds. If it still finds nothing, a yellow **Debug info** box lists what was received. Tap **Copy** and send that text so the extraction can be adjusted.
