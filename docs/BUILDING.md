# Build RoutePilot

## Get the physical-device IPA from Windows

The repository includes a GitHub Actions workflow that runs on **macos-26** with **Xcode 26.6**. It checks out source, verifies the XcodeGen and idevice archives, generates the Xcode project, tests the Swift package and the app on an available iPhone simulator, and packages the **arm64 iPhoneOS** build. If the runner has no iPhone simulator runtime, it performs a simulator compile and records the unavailable tests in the logs. The verifier inspects the Mach-O platform in addition to ZIP and application metadata.

1. Extract the **RoutePilot-source.zip** package and open a terminal in its **RoutePilot** directory.
2. Create a new **empty** GitHub repository in an account where you can run Actions. Choose private if you want to keep it private. The relative build paths expect the contents of the RoutePilot directory at the repository root, including **.github**.
3. Commit and push. Replace **YOUR-ACCOUNT** with your account name.

   ```powershell
   git init -b main
   git add .
   git commit -m "Add RoutePilot"
   git remote add origin https://github.com/YOUR-ACCOUNT/RoutePilot.git
   git push -u origin main
   ```

4. On GitHub, select **Actions → Build iOS IPA**. The push to **main** starts a run. To retry, choose **Run workflow → main → Run workflow**. Open the run and wait for the **ios** job to succeed.
5. Under **Artifacts**, select **RoutePilot-iOS**. Extract **RoutePilot.ipa** from the downloaded ZIP alongside **RoutePilot.ipa.sha256**. Use the [installation guide](INSTALLATION.md) for personal signing.
6. To also attach IPAs to versioned releases, set the repository Actions variable **PUBLISH_RELEASE** to **true**, then create and push a **v**-prefixed tag such as **v0.1.0**. The workflow creates or updates the matching release after the build succeeds. [GitHub workflow artifacts](https://docs.github.com/actions/managing-workflow-runs/downloading-workflow-artifacts)

On a Mac with Xcode 26.6 selected and its iOS SDK installed, run `bash scripts/build-ios.sh` from the repository root. Output is `dist/RoutePilot.ipa` with a SHA-256 file. The release archive has no provisioning profile and must be signed before installation.

## Build the Windows companion

Use x64 Python 3.12, Git, PowerShell, and a Windows desktop session for the packaged Qt window check. From the repository root:

```powershell
py -3.12 -m venv .venv
.\.venv\Scripts\python.exe -m pip install --only-binary=:all: --require-hashes -r desktop\build-requirements.lock
.\scripts\build-windows.ps1 -Python "$PWD\.venv\Scripts\python.exe"
```

Artifacts are **dist/RoutePilot-Windows.exe** and **dist/RoutePilot-Windows.zip**. The EXE bundles the interpreter and the PySide6 map UI. Its USB worker uses a separate local environment installed by **Windows-Setup.cmd** and the Windows PowerShell script it launches. The ZIP includes both files and the exact runtime lock. The build lock includes Pillow for regenerating the icon with `python scripts/make-icon.py`.

Run `python -m unittest discover -s tests -v` with the runtime installed to test the Python code. Run `swift test --package-path core` with a functioning Swift toolchain to test the pure Swift core. GitHub job logs include the test output and IPA verifier result.
