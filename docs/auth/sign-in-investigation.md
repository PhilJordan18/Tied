# Supabase sign-in investigation

[#13](https://github.com/PhilJordan18/Tied/issues/13). **Recommendation, adopted by Philippe: a one-time code sent by e-mail and typed in the app** ([decision](https://github.com/PhilJordan18/Tied/issues/14#issuecomment-7856472217), `docs/decisions.md`). Sign-in is built on it in [#14](https://github.com/PhilJordan18/Tied/issues/14).

The documentation below was read on 2026-12-17 (Toronto). Philippe replaced the throwaway prototype first planned with the acceptance of #14 ([record](https://github.com/PhilJordan18/Tied/issues/14#issuecomment-7856505471)). What was really run is in [Verified](#verified), and what was not is in [Not verified](#not-verified). Last updated on 2026-12-22, `dev` @ `a4a908c`.

## Method comparison

| Method | Friction and recovery | Platform and operating cost |
| --- | --- | --- |
| Email OTP | User requests and enters a code. Access to the mailbox is the recovery path. The pending invitation stays in the app that started sign-in. | Same app flow on web, iOS and Android. Requires transactional email for real invitees. No OAuth provider credentials. |
| Magic link | Lower typing friction. Opening the link may switch browser, device or app. Callback and state recovery would have to be verified in each context. | Requires redirect setup and transactional email. Email link security scanning and mismatched client context need verification. |
| Email/password | Familiar repeat sign-in. Password creation, confirmation and reset add screens and recovery flows. | Works across targets. Confirmation and reset still need email and validated callbacks. |
| Google / Apple | Familiar provider flow for users with an account. Recovery depends on that provider. | Documentation only. Google requires OAuth configuration and credentials. Apple integration requires account and signing setup. Apple guideline 4.8 applies to qualifying primary-account social logins and requires an equivalent login option with specified privacy properties. |

Sources: [Flutter OTP](https://supabase.com/docs/reference/dart/auth-signinwithotp), [passwordless email](https://supabase.com/docs/guides/auth/auth-email-passwordless), [password auth](https://supabase.com/docs/guides/auth/passwords), [Google](https://supabase.com/docs/guides/auth/social-login/auth-google), [Apple](https://supabase.com/docs/guides/auth/social-login/auth-apple), [App Store §4.8](https://developer.apple.com/app-store/review/guidelines/). As a release dependency, account creation also needs review against [Google Play account deletion](https://support.google.com/googleplay/android-developer/answer/13327111) and App Store account deletion requirements.

## Confirmed in documentation

- `supabase_flutter` 2.18.5 was the stable version on [pub.dev](https://pub.dev/packages/supabase_flutter/versions). It is the version pinned in `pubspec.lock` and used by every result below.
- Email OTP uses the email template's code variable and the client OTP verification call. Magic link uses the link template and configured destination. Default OTP resend interval is 60 seconds and expiry is one hour. These are the documented defaults; the values set on `tied-dev` are not recorded here. [Passwordless email](https://supabase.com/docs/guides/auth/auth-email-passwordless)
- The hosted built-in email provider has a project-wide limit of two messages per hour and restricts delivery to team addresses. A friends-and-family hosted beta therefore needs custom SMTP, which Philippe has configured (below). The Free plan lists 50,000 monthly active users. Email capacity is a separate constraint. [Rate limits](https://supabase.com/docs/guides/auth/rate-limits) · [SMTP](https://supabase.com/docs/guides/auth/auth-smtp) · [Pricing](https://supabase.com/pricing)

## Hosted SMTP decision (2026-12-18)

Philippe selected and configured Resend on tied-dev for M1. The verified sending domain is `nexusvault.dev`, the sender is `Tied <tied@nexusvault.dev>`, and the relay is `smtp.resend.com:465`. The dedicated sending credential stays in Supabase. Philippe visually checked the two French templates, Confirm sign up and Magic link or OTP, using the code variable. One manually triggered Auth email reached Yahoo spam in about one minute. The French Magic link or OTP template rendered and substituted an eight-digit code. That was the state on 2026-12-18; sign-up and sign-in from the app were verified later (see [Verified](#verified)). Brevo is out of M1.

- M1 sends French authentication emails in both interface languages. Since 2026-12-26, `tied-dev` sends them in French or English, by the account's language ([#129](https://github.com/PhilJordan18/Tied/issues/129)). #14 owns FR/EN email internationalisation with #8, including locale selection and a tested French fallback.
- [Resend Free](https://resend.com/pricing) lists 100 emails/day and 3,000/month. [Supabase](https://supabase.com/docs/guides/auth/auth-smtp) documents 30 emails/hour after enabling custom SMTP via Dashboard. Check the actual tied-dev rate limit and Resend plan before sends. Record Site URL and the exact redirect allowlist through an authorized read-only check.
- The hosted acceptance (H1 to H9 of the [QA checklist](https://github.com/PhilJordan18/Tied/issues/13#issuecomment-7827513956)) belongs to #14, and the invitation to #17. Philippe triggers the real sends and types the codes himself. Addresses, codes and secrets stay out of evidence.

## Contract for #14 and #17

- **Return after sign-in** (#14, built): the page asked for is kept through sign-in and restored afterwards, following [ADR 0001](../decisions/0001-routing.md). Only a known page of the app is accepted, never an external address. A code verifies the person in the app that asked for it, so no session is ever read from an address.
- **Invitation** (#17, not built): restoring the route only shows the invitation. Entering a room is a separate server operation, which checks the person, the expiry and the revocation. Its rules and its checks are in the [plan of #17](https://github.com/PhilJordan18/Tied/issues/17#issuecomment-7939622668), and no longer here.
- Privileged keys and SMTP credentials stay server-side. The client receives the publishable key only.

**Handed to [#71](https://github.com/PhilJordan18/Tied/issues/71)**: the local stack has to send a code as `tied-dev` does, which takes `otp_length: 8` and a template containing the code ([proposal](https://github.com/PhilJordan18/Tied/issues/71#issuecomment-7857684336)). The default local e-mail contains a link and no code. The local results below that needed an e-mail used a temporary copy of the configuration with such a template.

## Verified

Four kinds of evidence, never interchangeable: **automated** (tests, no server), **local** (a Supabase stack on the Mac, made-up address, mail catcher), **hosted** (`tied-dev`, real e-mail) and **physical** (a real phone).

| What | Kind | By, where, commit | Evidence |
| --- | --- | --- | --- |
| Sign up, sign in, restart, sign out on the web | Local | Session of #14, built-in browser, `233dcea` | [hand-off](https://github.com/PhilJordan18/Tied/issues/14#issuecomment-7857829043) |
| H1 to H8: new address, e-mail received, valid, wrong, expired and reused code, existing account, resend | Hosted | Philippe, web, `884f1fb` | reported by Philippe, [inventory](https://github.com/PhilJordan18/Tied/issues/14#issuecomment-7938712707) |
| Session kept after a restart, web | Hosted | Philippe, Safari, `884f1fb` | same inventory |
| Session kept after a restart, iPhone | Physical | Philippe, his own iPhone, before the present sign-in page | reported by Philippe, same inventory; commit not recorded |
| Sign in, wrong code, restart, sign out, restart, Android | Local, **emulator** | QA & Integration, Android 16, debug, Impeller off, `1f5799a` | [evidence](https://github.com/PhilJordan18/Tied/issues/14#issuecomment-7937978762) |
| Session ended by the server, app open then closed | Local, **emulator** | QA & Integration, access token life lowered to 2 minutes, `ce30349` | [evidence](https://github.com/PhilJordan18/Tied/issues/14#issuecomment-7939361041) |
| A new account and an account older than the profiles, then the display name (#15) | Local | QA & Integration, web, `72befb6` | [#156](https://github.com/PhilJordan18/Tied/pull/156) |
| Error states, resend delay, expired session, nothing left of the previous person | Automated | `flutter test`, in the suite since [#132](https://github.com/PhilJordan18/Tied/pull/132) | CI and Mac |
| Network permission in an Android release build | Build read, not launched | QA & Integration, `dbde489` | [note](https://github.com/PhilJordan18/Tied/issues/14#issuecomment-7939657822) |

A session ended by the server is noticed at its next renewal. Until then a screen can stay signed in, at most for the life of the access token. That is expected.

## Not verified

| What | Where it is followed |
| --- | --- |
| A physical Android phone, A1 to A11 of the [checklist](https://github.com/PhilJordan18/Tied/issues/14#issuecomment-7938687721) | #14, with Philippe |
| H9, sending limits reached on `tied-dev`: what the app shows, and the effective limits | #14, last, because it can block sending for a while |
| The present sign-in page on an iPhone | #14 |
| A session ended by the server on a physical phone, on iOS and on `tied-dev` | #14 |
| Two tabs: sign-out in one, seen by the other | #14 |
| VoiceOver and TalkBack | #10, #83 |
| Yahoo's SPF, DKIM and DMARC results for a received message; inbox instead of spam | Below; the DMARC record was added on 2026-12-26 |
| Site URL and redirect allowlist of `tied-dev` | Not recorded. No return link is used |
| Invitation: opened signed out, cancelled, expired, ended | #17 |

**Allowed to store:** versioned settings names, sanitized platform outcomes, commands, dates and synthetic placeholders. Keep OTPs, link tokens, session material, mailbox contents and provider credentials out of committed evidence and logs.

## Deliverability investigation (2026-12-18)

**State on 2026-12-26.** Philippe added the TXT record `_dmarc.nexusvault.dev` with `v=DMARC1; p=none;`, and public DNS returns it. The e-mail sent just before went to Yahoo's spam folder; those sent from about 30 minutes after went to the inbox. That does not prove the record is the cause: the earlier e-mails had been marked "not spam" in that same mailbox. A mailbox that never received Tied has to be tried before inviting anyone outside. Details on [#129](https://github.com/PhilJordan18/Tied/issues/129#issuecomment-8101246013).

The rest of this section is the investigation of 2026-12-18, before the record existed.

Public DNS returned SPF at `send.nexusvault.dev` and a DKIM public key at `resend._domainkey.nexusvault.dev`. The resolver returned NXDOMAIN for `_dmarc.nexusvault.dev`. These are DNS observations. Yahoo's per-message SPF, DKIM, alignment and DMARC results still need its sanitized Authentication-Results header. Compare the actual Return-Path and DKIM signing domain/selector to the verified Resend entries. Proposed DNS change for Philippe's approval: add one TXT record at `_dmarc.nexusvault.dev` with `v=DMARC1; p=none` if the authoritative zone still has no DMARC record. Leave existing SPF/DKIM in place unless headers or Resend identify a mismatch. Review message placement after propagation. See [Yahoo sender guidance](https://senders.yahooinc.com/best-practices/) and [Resend's Yahoo guide](https://resend.com/guides/email/deliverability/avoid-yahoo-spam-folder).
