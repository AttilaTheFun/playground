# Try a live edit on Mac

1. On macOS 15 or later, open the Shaker disk image, drag Shaker to
   Applications and open it. You can start without an account or Xcode.
2. Choose **File → New or Open Swift Package** (⌘O). Under **New Swift App**,
   name your app and choose a location. Shaker creates a folder containing
   a Swift package. Tap **Tap me** twice in the preview.
3. Choose **Connect Agent** → **Allow Editing & Preview**. In a trusted MCP
   client on this Mac, add an HTTP server. Use **Copy URL** for the address
   and **Copy Token** for the bearer token. Paste the token only into the
   client’s credential field. The client can read and change the open file,
   including unsaved text. You control Save.
4. Type or dictate this in the agent’s chat.

   > Read the counter with inspect. Make each tap add three, then run it.
   > Keep my current count and let me try the button.

   Tap once. The count should go from two to five. Preview currently
   supports a subset of SwiftUI including text and buttons.
5. Choose **Undo** to restore the code and **FTLS Preview** to run it again.
   **Save** writes your changes to the package. **Disconnect** revokes
   access. Remove the server from your client when finished. To uninstall,
   move Shaker from Applications to the Trash. Your project folder remains.

The connection works only from the same Mac. Reconnecting gives you a new
URL and token. Astra and voice input have yet to be verified with this build.
