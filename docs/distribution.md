# Distributing the phone apps

Preparation of [#85](https://github.com/PhilJordan18/Tied/issues/85). Google's and Apple's pages were read on 2026-12-24; rules and prices change, read them again before paying. The web app has [its own guide](web-hosting.md).

**Nothing is distributed.** There is no developer account, no upload key and no uploaded file. Each account, purchase, key and upload is Philippe's, with his own GO.

**Decision by Philippe, 2026-12-24** ([#175](https://github.com/PhilJordan18/Tied/issues/175#issuecomment-8046084654)): the trial with a second person, who has a Samsung, waits for the Play Store. The **internal test** is enough for it; publication is another, much larger step.

## The three stages

| | 1. Local development | 2. Internal test | 3. Store publication |
|---|---|---|---|
| Who gets the app | Philippe, by cable | Invited people | Everyone |
| Android | Exists | [100 people at most](https://support.google.com/googleplay/android-developer/answer/9845334?hl=en), by link | After [12 people have tested for 14 days in a row](https://support.google.com/googleplay/android-developer/answer/14151465?hl=en) |
| iOS | Exists | TestFlight | App Store review |
| Price, Android | $0 | **US$25, once** | Nothing more to Google |
| Price, iOS | $0 | [**US$99 a year**](https://developer.apple.com/programs/whats-included/) | The same membership |
| Other costs | None | None on the present plans | Supabase Pro, [from $25 a month](https://supabase.com/pricing) |
| Work left in Tied | None | Real data for playlists, lists and what a room is watching; more for [iOS](#ios) | [Three missing features](#stage-3-publication) and more |
| Who acts | Philippe or a session | Philippe, guided | Philippe, guided |

## Android

### What is ready

| | State |
|---|---|
| Identifier | `dev.nexusvault.tied`. **Permanent from the first upload** |
| Name and icon | "Tied", the knot ([#191](https://github.com/PhilJordan18/Tied/pull/191)) |
| Version | `version:` in `pubspec.yaml`. The number after `+` rises at each upload and is never used twice |
| The file to upload | Made and checked by one command, below |
| Phone backups | Turned off: the sign-in session does not leave the phone |

```bash
python3 tool/ci/android_publication.py config/supabase.<name>.json
```

It refuses wrong values, a secret, the sample data, a missing or debug signature, and libraries not ready for 16 KB pages. It uploads nothing. **Only the file it has just made may be uploaded.** For phones, the values must include `TIED_PUBLIC_ADDRESS`: invitation links start with it, and links already sent stop working if it changes.

### First, a real phone

**The release app has never been seen working on Android.** The emulator of this Mac cannot draw it, a [known problem](https://github.com/PhilJordan18/Tied/issues/78#issuecomment-7856993126) of the emulator with Impeller, Flutter's drawing engine. Everything seen so far came from a debug build with Impeller off.

This check needs no account and no payment, only an Android phone for a few minutes. **Do it before paying, and in any case before the trial for two.** It uses the sample data, so it says nothing of sign-in or of the server: those are first seen on Android in the internal test.

1. On the phone, with its owner's agreement: turn on *Developer options*, then *USB debugging*, and plug it in.
2. `flutter build apk --release --dart-define=TIED_DATA_SOURCE=fixtures`: sample data, no account, no server.
3. `adb install build/app/outputs/flutter-apk/app-release.apk`, then open Tied.
4. Look at: the icon and the name, Rooms, a room, the search page, a change of light or dark mode, the back button.
5. Remove the app, and turn *USB debugging* off. The version from the Play Store has another signature and does not install over this one.

**If the screen stays empty**

1. Close the app, open it again, and note the phone model and the Android version.
2. Keep what the phone says: `adb logcat -d > <file outside the repository>`.
3. Try a build with Impeller off, by adding this inside `<application>` in `AndroidManifest.xml`: `<meta-data android:name="io.flutter.embedding.android.EnableImpeller" android:value="false" />` ([Flutter's page](https://docs.flutter.dev/perf/impeller)).
4. If that shows the app, Impeller is the cause: open an issue with the model and the log, and decide there whether to distribute with it off. If not, the cause is elsewhere. **Either way, no upload before it is understood.**

### Stage 2: internal test

**Before inviting anyone**: with real data, sign-in, rooms, search and the page of a title work, but playlists and lists [still show an error](../README.md), and a room does not show what it is watching. A test for two is worth starting once they work.

In this order. All of it is Philippe's, guided by a session; he types passwords and card details himself.

| # | Step | To know |
|---|---|---|
| 1 | The check on a real phone, above | $0 |
| 2 | Open a **personal** Play developer account | US$25, once. 18 or over, [possibly an ID and a card in the legal name](https://support.google.com/googleplay/android-developer/answer/6112435?hl=en). The legal name, the country and a developer e-mail become public: use a separate address. The [full postal address only if the app earns money](https://support.google.com/googleplay/android-developer/answer/13628312?hl=en) |
| 3 | Prove access to [a physical Android phone, Android 10 or later](https://support.google.com/googleplay/android-developer/answer/14316361?hl=en) | Philippe has only an iPhone. The check is made in the Play Console app, **signed in on that phone with the Google account that owns the developer account**. On a borrowed phone, Philippe signs in himself and removes his account from the phone just after. Google may ask again later, on any such phone. **It does not say** whether a borrowed one is accepted, nor whether this comes before an internal test: read it in the console |
| 4 | Create the upload key | Below |
| 5 | Create the app, and keep [Google's app signing](https://support.google.com/googleplay/android-developer/answer/9842756?hl=en) | Google then holds the final key, and a lost upload key can be replaced |
| 6 | Put the site online: parts 2 and 3 of the [web guide](web-hosting.md#going-online-step-by-step) | Otherwise invitation links open nothing. *Paste a link*, in Rooms, works without it |
| 7 | Prove sign-up closed with `signup-check.sh`, make the file, upload it | **The proof is made again before every upload**: the app gives access to `tied-dev` |
| 8 | Add the person's Google address to the test and send the link; add their account to `tied-dev` | Address already confirmed, never Supabase's invitation ([web guide](web-hosting.md#2-tied-dev)) |

The *Data safety* form is [not asked for an app that is only in internal test](https://support.google.com/googleplay/android-developer/answer/10787469?hl=en). For the other forms, Google's pages do not say: read it in the console.

#### The upload key

```bash
keytool -genkeypair -keystore <folder outside the repository>/tied-upload.jks -alias upload -keyalg RSA -keysize 2048 -validity 10000
```

`keytool` asks for the password. Then write `android/key.properties`, which Git ignores:

```properties
storeFile=<full path of tied-upload.jks>
keyAlias=upload
storePassword=<password>
keyPassword=<the same password>
```

Keep a second copy of the `.jks` file and its password somewhere other than this Mac. Neither goes into the repository, an issue or a conversation.

### Stage 3: publication

Everything above, and:

| Google asks for | State in Tied | Who |
|---|---|---|
| A closed test: 12 people, 14 days in a row | No testers | Philippe |
| [Deleting one's account, from the app and from a web page](https://support.google.com/googleplay/android-developer/answer/13316080?hl=en) | By hand only, not possible for a room's creator | [#186](https://github.com/PhilJordan18/Tied/issues/186) |
| [Access for reviewers, reusable and without a one-time code](https://support.google.com/googleplay/android-developer/answer/15748846?hl=en) | Sign-in is only by e-mailed code | [#187](https://github.com/PhilJordan18/Tied/issues/187) |
| [Terms and reporting](https://support.google.com/googleplay/android-developer/answer/9876937?hl=en) for what people write | None | [#188](https://github.com/PhilJordan18/Tied/issues/188) |
| A privacy policy, public and in the app | Written ([#189](https://github.com/PhilJordan18/Tied/pull/189)), not online. It speaks of a private trial: rewrite it before publication | UI & Design |
| [Icon 512 px, banner 1024 × 500, two screenshots or more](https://support.google.com/googleplay/android-developer/answer/9866151?hl=en) | Not made | UI & Design |
| The forms | [Drafts below](#draft-answers-for-googles-forms) | Philippe |

Asked by us, not by Google: the session in secure storage (done with [#128](https://github.com/PhilJordan18/Tied/issues/128), **not yet tried on a real Android phone**), links that open the app ([#81](https://github.com/PhilJordan18/Tied/issues/81), which needs the fingerprint of **Google's** key, known after step 5), the device matrix ([#84](https://github.com/PhilJordan18/Tied/issues/84)), and a paid Supabase plan, for its backups, before opening sign-up.

### Draft answers for Google's forms

Prepared from [Google's definitions](https://support.google.com/googleplay/android-developer/answer/10787469?hl=en) and from what Tied stores today. **Read them again against the app on the day**: a new service or a new kind of data changes them.

| Data | Google's type | Collected | Purpose | Required |
|---|---|---|---|---|
| E-mail address | Personal info, *Email address* | Yes | Account management, app functionality | Yes |
| Name chosen in the app | Personal info, *Name* | Yes | App functionality | Yes |
| Account identifier | Personal info, *User IDs* | Yes | Account management, app functionality | Yes |
| Episodes watched, lists | App activity, *Other actions* | Yes | App functionality | Yes |
| Room names | App activity, *Other user-generated content* | Yes | App functionality | Yes |

| Question | Draft | Why |
|---|---|---|
| Is data shared? | **To settle** | Supabase, which stores it for us, is a service provider, and Google leaves those out. The members of a room see each other's name and progress: Google's page does not say whether that counts |
| Encrypted in transit? | Yes | The publication command accepts only `https` |
| Can a person ask for deletion? | Yes, by writing to Philippe; **from the app** after #186 | Not possible yet for a room's creator |
| Advertising | No | None in the app |
| Target audience | **Philippe's choice.** Suggested: 16 and over | Under 13 brings Google's rules for families; for ages 9 to 12, [direct contact between users is listed as unsuitable](https://support.google.com/googleplay/android-developer/answer/9867159?hl=en) |
| Content rating | Answered in the console | [Google's page](https://support.google.com/googleplay/android-developer/answer/9859655?hl=en) does not give the questions. Expect some about contact between users: names and room names are seen by other members |

**Credit to TMDB**: its notice is on the search page. Repeat it in the store description if the titles or posters are shown there.

## iOS

### What is ready

| | State |
|---|---|
| Identifier and name | `dev.nexusvault.tied`, "Tied". **Not yet installed on the iPhone with this identifier** |
| On a phone | An earlier build, signed for free, was tried on Philippe's iPhone ([#78](https://github.com/PhilJordan18/Tied/issues/78#issuecomment-7931361247)) |
| Archive | **Builds, unsigned**: `flutter build ipa --no-codesign` on 2026-12-24, at `9c11eb0`, with made-up values. Identifier, name, version `1.0.0` (1) and iOS 15.0 as the minimum are right. It proves neither the signature, nor the upload, nor that this build starts on an iPhone |
| Xcode | 26.3. Apple asks for [Xcode 26 or later](https://developer.apple.com/news/upcoming-requirements/) |
| Icon and launch image | The knot ([#206](https://github.com/PhilJordan18/Tied/issues/206)): light, dark and tinted icon, one launch image on black. Seen on simulators, **not yet on an iPhone** |
| Phone backups | The session is in the Keychain, readable on this phone only ([#128](https://github.com/PhilJordan18/Tied/issues/128)): on another phone the person signs in again. Language and appearance follow the backup. Not tried with a real restore |

### The file to upload

```bash
python3 tool/ci/ios_publication.py config/supabase.<name>.json
```

Made and checked by this one command, on a Mac ([#279](https://github.com/PhilJordan18/Tied/issues/279)). It refuses what the Android one refuses, and also a file that is not signed for the App Store by the right team. It uploads nothing. **Only the `.ipa` it has just made may be uploaded**: not an archive opened in Xcode.

**Today it refuses to start**, and signs nothing: it waits for `ios/ExportOptions.plist`, which Git ignores. Write that file only once the paid account exists:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>teamID</key><string>the paid team</string>
</dict></plist>
```

The Xcode project must name the same team. **Never write the free team there**: signing with it could tie `dev.nexusvault.tied` to that team ([#85](https://github.com/PhilJordan18/Tied/issues/85#issuecomment-8053962556)).

**Never tried on a file signed for the App Store**, since none can exist yet. At the first upload, read what the command says before believing it.

### Without paying

A free Apple account installs the app on [3 devices of one's own; the permission lasts 7 days](https://developer.apple.com/support/compare-memberships/), then the app must be installed again by cable. No TestFlight.

### Stages 2 and 3

| | TestFlight | App Store |
|---|---|---|
| Price | US$99 a year | The same |
| Account | [Legal age, two-factor authentication, legal name](https://developer.apple.com/programs/enroll/) | That legal name is shown as the seller |
| People | [100 internal testers](https://developer.apple.com/testflight/), each with a role in the account; 10,000 external ones, by e-mail or link | Everyone |
| Review by Apple | The first build for external testers | Every version |
| Lifetime | [90 days a build](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/) | None |

For a friend, *external tester* fits: no role in Philippe's account.

Left to do in Tied before TestFlight:

- the reasons for using certain system functions, which [Apple has asked for since 2024](https://developer.apple.com/news/upcoming-requirements/): the archive holds the privacy files of Flutter and of four libraries, and none for the app itself. Whether that is enough is **not checked**;
- the question on encryption, asked in App Store Connect. Tied only uses `https`; the page read does not say what to answer in that case.

For the App Store, [Apple's rules](https://developer.apple.com/app-store/review/guidelines/) also ask for:

- deleting one's account [inside the app](https://developer.apple.com/support/offering-account-deletion-in-your-app/): #186;
- an access for reviewers: #187. The page says nothing about one-time codes;
- for what people write: a filter, reporting, **blocking a person**, and a published contact: #188;
- a privacy policy, by link and in the app.

## Not known

| Question | Where the answer is |
|---|---|
| Does the release app show correctly on a real Android phone? | The first check above |
| Is a borrowed phone enough for Google? | Play console |
| Which forms are asked before an internal test? | Play console |
| Does a real backup or phone-to-phone transfer leave Tied out? | Two Android phones; the rule was only read in the built file |
| Would Google or Apple accept the app? | Their review |
