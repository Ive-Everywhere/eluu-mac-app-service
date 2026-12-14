# Eluu Desktop releases

Eluu Desktop's source is private. This repo only signs finished builds and hosts the downloads.

The workflow lives on the `devices-main` branch, and runs when `desktop-release.json` changes there.

1. Build the app and upload it as `unsigned.zip` to a **draft** release tagged `desktop-vX.Y.Z`, targeting `main`.
2. Push `desktop-release.json` to `devices-main`:
   `{"step": "sign", "version": "X.Y.Z", "sha256": "<SHA-256 of unsigned.zip>"}`.
   It signs and notarizes the app, then replaces the unsigned file with the installer, the update and `latest.json`.
3. Download the installer from the draft and test it on a Mac.
4. Push `{"step": "publish", "version": "X.Y.Z"}` to the same file. Installed apps can then find the update.

Keep these rules:

- **Never mark an Eluu Desktop release as latest.** The Eluu AI app updates from this repo's latest release.
- **Never delete the `desktop-feed` release.** Installed copies of Eluu Desktop check it for updates.
- Workflow logs here are public.

Builds are for Apple silicon only.
