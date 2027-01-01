# Edit a Swift file with a desktop agent

Try one edit with the FTLS preview on a Mac. You need Shaker and a local
desktop MCP client. The preview can run a self-contained SwiftUI view.

## Open a small SwiftUI view

Save this text in a new plain text file called `Taps.swift`.

```swift
import SwiftUI

struct CounterScreen: View {
    @State private var count = 0

    var body: some View {
        VStack {
            Text("Tapped \(count) times")
            Button("Tap me") { count += 1 }
        }
    }
}
```

Choose **File → Open Swift File…** in Shaker and select `Taps.swift`.
If the command is missing, choose the **SwiftUI** renderer in
**Settings → Rendering** and reopen Shaker.

## Connect a local agent

Shaker autosaves changes to disk, including changes made by an agent.
Allowing access lets local apps running as you read and edit the active
Swift file, including unsaved text. Access follows your selection across
files and projects and stays on across launches until you turn it off.

1. Choose **Project → MCP Setup…** or open **Shaker → Settings…** (⌘,)
   and choose **MCP Setup**. Select **Allow Editing & Preview** for this
   exercise. If Shaker asks you to allow access again after an upgrade,
   review the permission before reconnecting.
2. In your desktop client, add a local MCP server named **Shaker** using
   **STDIO**. In Shaker, use **Copy Command** for the executable path and
   **Copy Argument** for its only argument, `--mcp`. Save and restart the
   client connection. See [OpenAI’s desktop setup guide](https://learn.chatgpt.com/docs/extend/mcp#configure-in-the-chatgpt-desktop-app)
   for ChatGPT on the Mac.
3. Check that **Active file** in MCP Setup is `Taps.swift`.
   **Desktop** shows **Connected** when your client connects.
   Leave this file selected and ask your agent to make one edit.

   > Inspect the active file in Shaker. If it is Taps.swift and the
   > button still adds one, replace just `count += 1` with `count += 3`.
   > Run the updated revision with reset enabled. Tap the button once
   > and tell me what the screen says.

4. Check that the saved file now uses `count += 3` and that the
   preview reports “Tapped 3 times”. Choose **Edit → Undo** (⌘Z) to
   return to adding one or **Edit → Redo** (⇧⌘Z) to restore the edit.
   Shaker autosaves both.
5. Choose **Disconnect and Turn Off** in MCP Setup when you’re done.
   Closing a file only pauses access. If you quit with access enabled,
   restart the client connection after reopening Shaker.

**Allow Editing** lets the agent save changes without preview access.
Review the source yourself before you run it. Read more about the
[editor tools and permissions](automation.md#edit-together-in-a-desktop-window).

## Work in your own package

- **File → New Project…** (⌘N) creates a Swift package. Choose a name and
  location, click **Next**, select a template and click **Create**.
- **File → Open…** (⌘O) opens a folder containing `Package.swift`.
  **File → Open Swift File…** opens just one file. Use **View → Reveal in
  Project Navigator** (⇧⌘J) to find the selected file in the sidebar.
- The toolbar lists products Shaker can identify without running the
  manifest. Select an executable and choose **Project → Run** (⌘R).
  The app opens in a separate window with its own **Show Inspector**
  (⌥⌘I). Close it or choose **Project → Stop** (⌘.) to return to editing.
  [Preview and Run](automation.md#preview-and-run-on-apple-platforms) support
  different parts of an app.
- Control-click a package for **Refresh Files** or **Show in Finder**.
  For an external package, **Choose Folder Again…** reconnects a moved
  folder. **Remove from Sidebar** leaves its files on disk.
- If autosave pauses, [review the other copy or save your edits separately](automation.md#edit-a-swift-file-in-a-checkout).
  **File → Show Recovery Copies in Finder** shows earlier versions.

For projects created with built-in chat, Control-click the project and
choose **Show Project History** to read its old conversations. Shaker
[leaves old provider keys in place](shaker.md#upgrading-from-a-version-with-built-in-chat).
