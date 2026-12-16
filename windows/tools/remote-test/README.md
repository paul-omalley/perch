# Remote test of Perch on a Windows PC

For testing new builds on a real Windows PC on the same network, driven from the Mac by Claude. Nothing here is part of Perch itself.

## One-off setup on the Windows PC (about five minutes)

1. Copy this whole `remote-test` folder to the PC (for example to Downloads) and open **PowerShell as administrator** in it.
2. Turn on SSH, key login only, reachable from your own network only. Use the public key Claude gives you (the contents of `~/.ssh/perch_test_pc.pub` on the Mac):

   ```powershell
   Set-ExecutionPolicy -Scope Process Bypass -Force
   .\setup-ssh.ps1 -PublicKey "ssh-ed25519 AAAA... claude-perch-test-..."
   ```

   It prints the PC's address and your user name. Optional: `-AllowFrom 192.168.1.0/24` limits logins to your network range.
3. In a normal (not administrator) PowerShell, signed in as the user whose desktop should be tested, start the helper that takes screenshots and presses things:

   ```powershell
   .\PerchTestHelper.ps1 -Install
   ```

   It starts when you sign in. The helper can only take screenshots, move and click the mouse, send keys, type text, list windows and list or press named controls. It cannot run programs; requests are files in `C:\PerchTest\inbox`, and only you and Administrators can write there.
4. Tell Claude the address and user name.

## Using it from the Mac

The Mac's key `~/.ssh/perch_test_pc` has a passphrase (Datadog IT requires one) stored in the macOS Keychain, and `ptest.sh` loads it into the system ssh-agent on each run. If the Keychain entry is ever lost, make a new key and re-run `setup-ssh.ps1` on the PC with the new public key.

```bash
export PTEST_HOST=you@192.168.1.50
windows/tools/remote-test/ptest.sh ping
windows/tools/remote-test/ptest.sh shot          # saves the picture in ~/Developer/perch-test-shots
windows/tools/remote-test/ptest.sh uia-list Perch
windows/tools/remote-test/ptest.sh uia-click Perch "Keep Awake"
windows/tools/remote-test/ptest.sh keys "^k"
```

Over plain SSH Claude can also copy an installer over with `scp`, install it, start Perch, run `Perch.exe --selftest-ui` and the other check flags, read `%APPDATA%\Perch\logs\perch.log`, and use the `perch` command-line tool.

## Limits

* A locked screen or a disconnected remote desktop session cannot be screenshotted: stay signed in with the screen on while testing.
* It cannot press physical buttons on a mouse. For hardware tests, press them yourself while Claude reads the log.
* Screenshots show all screens as one big picture.

## Undo everything

```powershell
.\PerchTestHelper.ps1 -Uninstall        # as the user
.\setup-ssh.ps1 -Remove                 # as administrator: removes the key, the firewall rule, stops SSH and restores sshd_config
```
Delete `C:\PerchTest` if you like.
