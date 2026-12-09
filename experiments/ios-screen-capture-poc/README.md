# iOS Screen Capture Feasibility POC

A standalone, user-authorized iOS 27+ ScreenCaptureKit test. This directory is not part of Poki's iOS app target and does not modify or integrate with the main app.

## What this POC does

The app opens Apple's system content-sharing picker for a full-display selection. After the user confirms sharing, it starts an `SCStream` and subscribes to `.screen` sample buffers. It accepts at most one video frame per second, and only while this POC app is in the background. When the user returns, it shows the last accepted frame and the sample count.

This is deliberately limited: no microphone or app audio, no OCR, no automated taps or cross-app control, no automation, no video recording, no network transfer, and no persistent frame storage. Only the most recently sampled JPEG is kept in memory. The user can stop the stream in the POC or end screen sharing through iOS.

## Build and install

Requirements: macOS with Xcode 27 or later, XcodeGen, and an iPhone or iPad running iOS/iPadOS 27 or later for runtime testing.

```sh
brew install xcodegen
scripts/build.sh
```

The build script creates `out/ScreenCapturePOC-unsigned.ipa` and `out/SHA256SUMS`. The IPA is a standard unsigned device package; it must be signed with a valid iOS signing identity before installation. No App Group or Broadcast Upload Extension is used. The CI workflow only builds/packages the device IPA; iOS 27 simulator SDKs do not establish the full physical-device picker-and-background-capture path.

## Physical-device test

1. Sign and install the IPA on an iOS 27+ device.
2. Open **Screen Capture POC** and tap **Start capture**.
3. In Apple's system picker, choose the full display and confirm sharing.
4. Switch to a harmless, unprotected screen in another app (for example, a Notes page with a visible test phrase). Leave it there for a few seconds.
5. Return to the POC. Check that the background sample count increased and the preview shows the screen that was visible in the other app before returning.
6. Tap **Stop** or end sharing using the iOS system control.

A successful physical-device run would support only this narrow statement: with the user explicitly approving full-display sharing, the POC received screen video samples while it was in the background and displayed a sampled frame of the tested, unprotected foreground app. It would not establish support for every app, protected content, any particular frame rate beyond this POC's one-frame-per-second cap, or ongoing availability after app termination.

## Current verification status

A successful Xcode device build and unsigned IPA package prove that the project compiles and packages against the iOS SDK. They do **not** prove that the system picker, cross-app frame delivery, or background behavior works on a physical device. Those runtime checks require a signed iOS 27+ iPhone or iPad and must be recorded separately. This sandbox cannot run Xcode or control a physical iPhone, so do not describe the cross-app behavior as already confirmed unless the device test above is performed.

## Platform notes and sources

- Apple's [ScreenCaptureKit framework documentation](https://developer.apple.com/documentation/screencapturekit) says to add `NSScreenCaptureUsageDescription` to the app's Info settings before requesting screen-recording access.
- Apple's [iOS ScreenCaptureKit sample](https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-on-ios) requires iOS 27 or later, presents the system content-sharing picker, starts an `SCStream` from the selected filter, and uses the `screen-capture` background mode so full-display capture can continue while the app is not frontmost.
- Apple's [`SCContentSharingPicker`](https://developer.apple.com/documentation/screencapturekit/sccontentsharingpicker) is the system picker for managing capture streams; the POC asks for `.display` selection and hides camera and microphone controls.
- Apple's [`SCStreamOutput`](https://developer.apple.com/documentation/screencapturekit/scstreamoutput) documentation says the stream delivers frame data through `stream(_:didOutputSampleBuffer:of:)` after capture starts.
- Screen capture is not guaranteed to reveal protected content. Apple's [screen-capture privacy documentation](https://developer.apple.com/documentation/uikit/uiscreen/iscaptured) notes that FairPlay Streaming encrypted video is blacked out during screen recording or mirroring.
