# MyTestApp — YouTube Share Extension

A minimal iOS app with a **Share Extension**. In YouTube, tap **Share**, pick **My Test App**, and a screen opens showing the video's URL. It saves the link to your own server, which also returns an AI analysis of the video (summary, main insights, conclusion, …).

## Contents
- `MyTestApp/`: the main SwiftUI app (a simple placeholder screen).
- `ShareExtension/`: the share extension.
  - `ShareViewController.swift`: hosts the SwiftUI screen.
  - `Config.swift`: **your server address and API key (edit this once)**.
  - `ShareView.swift`: finds the shared URL, displays it, saves it, and shows the video analysis.
  - `MarkdownText.swift`: displays the analysis text (paragraphs, bullet and numbered lists, bold, italic, links).
  - `LinksAPI.swift`: sends the URL to your server (`POST /api/links`) and can ask it to analyze the video again (`POST /api/links/{id}/analyze`).
  - `Info.plist`: share-extension settings (accepts 1 web URL or text).
  - `Base.lproj/MainInterface.storyboard`: the extension's entry point.

## How to run it
1. Double-click **`MyTestApp.xcodeproj`** to open it in Xcode.
2. **Set your Team on both targets.** In the project navigator, select the blue *MyTestApp* project:
   - Under **Targets → MyTestApp → Signing & Capabilities**, choose your **Team** (your Personal Team works).
   - Do the same for **Targets → ShareExtension**.
   - If Xcode reports that the bundle identifier is taken, change `com.example` to something unique, such as `com.yourname`. Use the same prefix on both targets, so the extension's ID stays `<app id>.ShareExtension`.
3. **Set your server in `ShareExtension/Config.swift`** (see the next section).
4. Connect your iPhone, select it as the run destination, choose the **MyTestApp** scheme, and press **Run** (⌘R).
   - The first time, you may need to trust the developer on your iPhone: **Settings → General → VPN & Device Management**. You may also need to turn on **Developer Mode**.
5. Open **YouTube**, play a video, and tap **Share**.
6. Scroll the row of app icons to the end and tap **More**. Turn on **My Test App**, and optionally drag it to the top of the list.
7. Tap **My Test App**. A sheet opens showing the video URL and saves it automatically. Tap **Done** to close it at any time.

## Connect it to your server (Config.swift)
Open `ShareExtension/Config.swift` and replace the two placeholders:

```swift
static let baseURL = "https://YOUR-APP.onrender.com"   // your Render URL, no slash at the end
static let apiKey  = "PASTE-YOUR-API-KEY-HERE"          // the same key your server checks
```

- **baseURL**: the address Render shows for your service, such as `https://my-links.onrender.com`. To check it, open `<baseURL>/health` in Safari. It should show `{"status":"ok"}`.
- **apiKey**: the secret key configured on your server. The app sends it in the `X-API-Key` header.

Run the app again from Xcode after editing, so the iPhone gets the new values.

### What you'll see when sharing
- **Analyzing video…** (for YouTube links) or **Saving…** (other links), with a seconds counter: the server gets the video's transcript and asks Gemini to analyze it, which usually takes 5–15 seconds. A free Render server sleeps when unused, so the first save can take another 30–60 seconds. The app waits up to 120 seconds.
- **Saved ✓ followed by the analysis**: one card per section (for example *Summary*, *Main insights*, *Conclusion*). The sections come from the prompts configured on the server, so their number and titles can change. Scroll to read them all.
- **Saved ✓** only: the link is saved but wasn't analyzed (not a YouTube video, or an older server without analysis). The video title appears if the server found one.
- **Saved, but analysis failed: …** with a **Retry analysis** button: the link is saved, but the transcript or the analysis failed (for example, the video has no captions). Tap **Retry analysis** to try again.
- **An error with a Retry button**: the link could not be saved. For example:
  - *The server rejected the API key (401)*: check `apiKey`.
  - *Can't reach the server*: the server may be down or still starting. Tap **Retry**.
  - *The server isn't set up yet*: you haven't edited `Config.swift` yet.

## Debugging the extension
In Xcode, pick the **ShareExtension** scheme (Xcode creates it automatically) and press Run. When Xcode asks which app to launch, choose **YouTube**. You can then set breakpoints in `ShareView.swift`.

## If it says "No URL found"
The extension checks every format the other app sends: links, plain text, rich text, and raw data. It uses the first `http(s)` link it finds. If it still finds nothing, a yellow **Debug info** box lists what was received. Tap **Copy** and send that text so the extraction can be adjusted.
