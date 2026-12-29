# Work with GitHub from the native CLI

Use ordinary Git and `shaker project` for a local checkout. No sign-in is
needed for local work, export or MCP. These experimental commands are
for people who want to open or commit a single project file directly
through GitHub. The browser player supports opening a pinned Gist.

## Sign in

Use a GitHub App with device flow enabled. Its public client ID goes in
`--client-id`. Never pass a secret, personal access token or refresh token.
Grant Contents read and write on the selected repositories and Gists write
for sharing. Install the app on the repositories you want to edit.

Each command shows a code for https://github.com/login/device. Check the
app name and permissions there. Enter only the code you just requested.
Shaker verifies the signed-in identity with GitHub and prints the account
on standard error. The command keeps its credential in memory until it
exits. You can revoke the authorization in GitHub settings.

## Open and save

Use an existing branch and a file path relative to the repository root.
Swift and Shaker files must be UTF-8 and no larger than 1,000,000 bytes.
The CLI writes to a new local filename and prints the blob revision.

```sh
revision=$(shaker github open owner/repo Games/Slalom/Main.swift \
  --branch winter --client-id "$CLIENT_ID" -o Main.swift)
# Edit Main.swift and review the change.
shaker github save owner/repo Games/Slalom/Main.swift Main.swift \
  --branch winter --client-id "$CLIENT_ID" --base "$revision"
```

Save prints the next revision. Use `--create` in place of `--base` only to
add a new file. The Contents API commits that file alone. A conflicting
change stops the save. Open the remote file under another name, compare
both copies, then save the merged file against the new revision. If the
connection drops during a write, check GitHub before repeating it.

## Publish a copy

```sh
shaker github share Main.swift --client-id "$CLIENT_ID" --player "$PLAYER_URL"
```

Use the HTTPS address of a trusted deployed Shaker player. Check your Swift
runs there first. Shaker previews the exact source, quoting each line for
the terminal. Enter PUBLISH to upload one Main.swift file of at most 64 KiB
to a new unlisted Gist. Anyone with the link can read and remix the source.
No assets, other files, current game state or credentials are attached
automatically. Check for private information inside the source itself.

The printed player link pins the Gist ID and revision. Editing the Gist
later leaves that link pointing at the shared revision. Deleting the Gist
can break the link. A recipient needs no account to play or remix.
