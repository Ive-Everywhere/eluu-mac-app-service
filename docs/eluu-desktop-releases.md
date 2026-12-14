# Eluu Desktop releases

Eluu Desktop's source is private. This repo only signs finished builds and hosts the downloads.

1. Build the app and upload it as `unsigned.zip` to a **draft** release tagged `desktop-vX.Y.Z`.
2. Run **Release Eluu Desktop** with step `sign`, the version and the SHA-256 of `unsigned.zip`.
   It signs and notarizes the app, then replaces the unsigned file with the installer, the update and `latest.json`.
3. Download the installer from the draft and test it on a Mac.
4. Run the workflow again with step `publish`. Installed apps can then find the update.

Keep these rules:

- **Never mark an Eluu Desktop release as latest.** The Eluu AI app updates from this repo's latest release.
- **Never delete the `desktop-feed` release.** Installed copies of Eluu Desktop check it for updates.
- Workflow logs here are public.

Builds are for Apple silicon only.
