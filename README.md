# Focus Lock

Choose apps, set a duration, and start a focus session. Focus Lock locks the app selection and duration until the session expires. Each device has its own selection and timer.

| Platform | Enforcement | Custom duration |
| --- | --- | --- |
| iOS and iPadOS 17+ | Screen Time shields the apps and app categories you select. A Device Activity extension removes the shield at expiry, including when Focus Lock is closed. | 15 minutes to 24 hours |
| macOS 14+ | An Endpoint Security system extension denies launch attempts for selected apps in your user account before the executable runs. The extension stays active when you quit Focus Lock. | 1 minute to 24 hours |

## Build and install

Open `FocusLock.xcodeproj` on a Mac with Xcode 16 or newer and device support for your OS version. Set `FOCUSLOCK_IDENTIFIER_PREFIX` in `Configuration/Identifiers.xcconfig` to a unique reverse-DNS prefix. Use the same Apple Developer team for the app and its extension.

### iPhone or iPad

1. Select the **Focus Lock iOS** scheme. Set your Apple Developer Program team on **Focus Lock iOS** and **Activity Monitor** under **Signing & Capabilities**.
2. Enable **Family Controls** on both App IDs. Register and attach the same **App Group** to both targets. With the example prefix, the IDs are `com.example.focuslock.ios` and `com.example.focuslock.ios.monitor`, and the group is `group.com.example.focuslock.ios`.
3. Connect a physical iPhone or iPad, select it as the run destination, and run from Xcode. Enable Developer Mode on the device if prompted.
4. Open Focus Lock, tap **Allow Screen Time access**, choose your apps and duration, and tap **Start focus session**.

For TestFlight or App Store distribution, request the Family Controls distribution entitlement for **both** App IDs. [Apple’s Family Controls signing guide](https://developer.apple.com/documentation/familycontrols/requesting-the-family-controls-entitlement)

### Mac

1. Request the **Endpoint Security** entitlement for the **Launch Blocker** bundle ID, which is `com.example.focuslock.mac.blocker` with the example prefix. Apple must approve this capability for your developer team. [Apple’s system-extension entitlement page](https://developer.apple.com/system-extensions/)
2. Select the **Focus Lock macOS** scheme. Set the same team on **Focus Lock macOS** and **Launch Blocker**. Sign with your Developer ID setup and use a provisioning profile for the extension that includes `com.apple.developer.endpoint-security.client`. The app has the system-extension installation entitlement.
3. Build, copy the resulting **Focus Lock.app** to **Applications**, and open it there. Click **Enable protection**. Approve the extension in System Settings and enable **Focus Lock Blocker** under **Privacy & Security → Full Disk Access**.
4. Choose apps, quit any selected apps that are still open, set the duration, and click **Start focus session**.

`systemextensionsctl list` shows whether macOS enabled the extension. [Apple’s installation and testing guide](https://developer.apple.com/documentation/endpointsecurity/monitoring-system-events-with-endpoint-security)

## Verify on your devices

- Start a short session with an app you can easily close. Attempt to open it from the Home Screen, Dock, or Finder as applicable.
- Close Focus Lock and try to open the selected app again. Try once more after expiry. On iOS, Screen Time delivers the expiry callback when the device is next used.
- On the Mac, attempt to start a new session while a chosen app is already open. Focus Lock should ask you to quit it before starting.
- Start a session that crosses midnight, or restart the device during an active session, and verify that the displayed end time and blocking behavior match.

## Platform limits

Device owners can revoke individual Screen Time access in Settings. A Mac administrator can disable or remove the system extension. Protection depends on those OS permissions. If Screen Time access was revoked and regranted, choose the apps again so the selection uses fresh Screen Time tokens.

The Mac extension matches selected apps by executable path or signing identity. For unsigned apps, moving or copying the executable to another path can change what it matches. The extension loads unexpired sessions on startup and checks the end time on each launch request.
