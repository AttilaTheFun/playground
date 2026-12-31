# Try a live edit in Shaker

Give the courier in [Orbit](orbit.md) an extra push in midair. You can
try this on macOS 15 or later with Shaker and a local desktop MCP client.
Shaker includes the compiler and game. You don't need Xcode or a Shaker
account for this walkthrough.

## Open the game

1. Drag **Shaker** to **Applications** and open it. Select **Orbit** in
   the sidebar. If it’s hidden, choose **File → Examples → Show Orbit**.
   If the package commands are missing, set the Shaker renderer to
   **SwiftUI** in **Settings → Rendering** and reopen Shaker.
2. Choose **File → Open Quickly…** (⇧⌘O) and open `Gravity.swift`. In a
   fresh copy, `gravityV1` ends with `return 0`. If you want to keep earlier
   edits, Control-click **Orbit** and choose **Save Fresh Copy of Orbit…**.
   Select the new copy in the sidebar.
3. Choose **View → Show Preview** (⌥⌘Return) if needed. Click **Start Live
   Preview**. Wait for **Live**, **Ground 0.0** and **Air 0.0**. Opening a
   project alone leaves the live function stopped.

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
3. Check that **Active file** in MCP Setup is `Gravity.swift`.
   **Desktop** shows **Connected** when your client connects.
   Leave this file selected and ask your agent to make one edit.

   > Inspect the active file in Shaker. If it’s Gravity.swift and gravityV1
   > still returns zero, replace only `return 0` with `return airborne * 4.0`.
   > Inspect again and tell me the Ground and Air results once the new
   > revision is live.

4. Look for **Ground 0.0** and **Air 4.0**. Choose **Begin flight**. Press
   **Jump**, release it, then press **Jump** again while airborne. The
   second press adds 4 m/s of forward speed. Use **Edit → Undo** (⌘Z)
   to return to zero or **Edit → Redo** (⇧⌘Z) to restore the boost.
   Shaker autosaves both.
5. Choose **Disconnect and Turn Off** in MCP Setup when you’re done.
   Closing a file only pauses access. If you quit with access enabled,
   restart the client connection after reopening Shaker.

**Allow Editing** lets the agent save changes without preview access.
Review the source yourself. For a running Orbit preview, click **Apply**
to try a pending change. For a stopped preview, click **Start Live
Preview**. Disconnecting or reopening the project doesn't apply it.

Only `gravityV1` changes live. It returns an impulse from −12 to 12 m/s.
If an edit fails to compile, the previous working function stays in
the game while the edited text remains on disk. Correct it or use Undo.
The agent’s `run` and `tap` tools are for [supported SwiftUI screens](automation.md#edit-together-in-a-desktop-window).
You control the game.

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
