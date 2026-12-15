# Publishing Focus updates

A push to main does not trigger an update. Focus reads the signed appcast attached to the latest stable GitHub release. Each release includes a full universal app so users can skip versions.

1. Increase the version in `Resources/Version.txt`. Use three numbers such as `1.1.1` with minor and patch values from 0 to 99. The build number is major × 10000 + minor × 100 + patch.
2. From the repository root on the release Mac, run `bash scripts/release.sh`. This builds for Apple silicon and Intel and verifies the archive and feed signatures. Allow the Sparkle tools to use the Focus key in Keychain when prompted.
3. Test the upgrade from the previous build. Check that an active round delays the restart and that the app reopens after the timer resets. Verify that settings and history survive.
4. Commit the version and code, then push the tested commit to GitHub. Publish both files together from that same commit.

```bash
version=$(cat Resources/Version.txt)
gh release create "v$version" "dist/v$version/Focus-$version.zip" "dist/v$version/appcast.xml" \
  --target "$(git rev-parse HEAD)" --title "Focus $version" --generate-notes --latest
```

Check that the latest release serves the exact signed feed and ZIP. Never edit a signed file or reuse a version number. To roll back a change, publish the corrected code with a higher version.

The private Ed25519 key lives in the release Mac's login Keychain under the Sparkle account `com.colehollander.focus`. Keep a secure backup following [Sparkle's signing instructions](https://sparkle-project.org/documentation/). Never commit the private key. Losing it can require every user to reinstall manually. The repository contains only the public key.
