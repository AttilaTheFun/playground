# Try a live edit in Shaker

Use the ChatGPT Mac app on the same Mac as Shaker. This walkthrough
needs macOS 15 or later. You can use Shaker without Xcode or a Shaker account.

1. Drag **Shaker** to **Applications** and open it. Press **⌘,** in
   Shaker, then choose **MCP Setup → Allow Editing & Preview**. Local
   apps running as you can now read and change the active Swift file,
   including unsaved text. Access follows the file you select until you
   disconnect. Try it with a sample.
2. Choose **File → New or Open Swift Package** (⌘O) in Shaker. Name
   your app, choose a location and click **Tap me** twice in the preview.
   Leave the editor open.
3. In ChatGPT, open **Settings → MCP servers → Add server**. Name it
   **Shaker** and choose **STDIO**. Use **Copy Command** in Shaker and
   paste into Command. Paste **Copy Argument** into Arguments. If you see
   only one command field, add a space and `--mcp` after the command.
   Choose **Save**, then **Restart**. Type `/mcp` in ChatGPT to check.
4. In a chat on this Mac, type or dictate the following request.

   > Use Shaker to make my counter add three per tap. Run the preview,
   > keep my current count and let me try the button.

   Click **Tap me** once. The count should go from two to five.
   Click **Undo**, then **FTLS Preview**. The next tap should give six.
5. **Save** (⌘S while the editor is visible) writes the Swift file to your
   project folder. **Disconnect** turns off access in Shaker. Closing just
   the file leaves the client connected and idle. After quitting Shaker,
   restart the server in ChatGPT when you next use it. To remove it, remove Shaker from ChatGPT’s MCP
   servers. Moving Shaker to the Trash leaves your project folder intact.

Upgrading from 0.70? Keep the command and argument you already set up.
Allow access once in Shaker’s new **MCP Setup** pane. A previous file grant
doesn’t grant app-wide access. You can read old conversations under
**History**. Shaker [leaves old provider keys in place](shaker.md#upgrading-from-a-version-with-built-in-chat).

Preview supports a subset of SwiftUI including text and buttons. A scripted
client exercised the connection on Mac and Linux. The ChatGPT app and
macOS Dictation still need testing together. See [OpenAI’s desktop setup guide](https://learn.chatgpt.com/docs/extend/mcp#configure-in-the-chatgpt-desktop-app).
