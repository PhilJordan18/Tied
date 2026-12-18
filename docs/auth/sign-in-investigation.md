# Supabase sign-in investigation

[#13](https://github.com/PhilJordan18/Tied/issues/13). Documentary evidence read on 2026-12-17 Toronto. Philippe selected email OTP as the first method. Final validation requires the prototype and permission review. Local web and simulator validation is pending.

## Method comparison

| Method | Friction and recovery | Platform and operating cost |
| --- | --- | --- |
| Email OTP | User requests and enters a code. Access to the mailbox is the recovery path. The pending invitation stays in the app that started sign-in. | Same app flow on web, iOS and Android. Requires transactional email for real invitees. No OAuth provider credentials. |
| Magic link | Lower typing friction. Opening the link may switch browser, device or app. A link-based prototype must verify callback and state recovery in each context. | Requires redirect setup and transactional email. Email link security scanning and mismatched client context need verification. |
| Email/password | Familiar repeat sign-in. Password creation, confirmation and reset add screens and recovery flows. | Works across targets. Confirmation and reset still need email and validated callbacks. |
| Google / Apple | Familiar provider flow for users with an account. Recovery depends on that provider. | Documentation only. Google requires OAuth configuration and credentials. Apple integration requires account and signing setup. Apple guideline 4.8 applies to qualifying primary-account social logins and requires an equivalent login option with specified privacy properties. |

Sources: [Flutter OTP](https://supabase.com/docs/reference/dart/auth-signinwithotp), [passwordless email](https://supabase.com/docs/guides/auth/auth-email-passwordless), [password auth](https://supabase.com/docs/guides/auth/passwords), [Google](https://supabase.com/docs/guides/auth/social-login/auth-google), [Apple](https://supabase.com/docs/guides/auth/social-login/auth-apple), [App Store §4.8](https://developer.apple.com/app-store/review/guidelines/). As a release dependency, account creation also needs review against [Google Play account deletion](https://support.google.com/googleplay/android-developer/answer/13327111) and App Store account deletion requirements.

## Confirmed in documentation

- `supabase_flutter` 2.18.5 is the stable version observed on [pub.dev](https://pub.dev/packages/supabase_flutter/versions). Installation and runtime remain unverified.
- Email OTP uses the email template's code variable and the client OTP verification call. Magic link uses the link template and configured destination. Default OTP resend interval is 60 seconds and expiry is one hour. Check actual settings in the disposable prototype. [Passwordless email](https://supabase.com/docs/guides/auth/auth-email-passwordless)
- The hosted built-in email provider has a project-wide limit of two messages per hour and restricts delivery to team addresses. A friends-and-family hosted beta therefore needs custom SMTP configured by the project owner. The Free plan lists 50,000 monthly active users. Email capacity is a separate constraint. [Rate limits](https://supabase.com/docs/guides/auth/rate-limits) · [SMTP](https://supabase.com/docs/guides/auth/auth-smtp) · [Pricing](https://supabase.com/pricing)

## Hosted SMTP decision (2026-12-18)

Philippe selected and configured Resend on tied-dev for M1. The verified sending domain is `nexusvault.dev`, the sender is `Tied <tied@nexusvault.dev>`, and the relay is `smtp.resend.com:465`. The dedicated sending credential stays in Supabase. Philippe visually checked the two French templates, Confirm sign up and Magic link or OTP, using the code variable. One manually triggered Auth email reached Yahoo spam in about one minute. The French Magic link or OTP template rendered and substituted an eight-digit code. Inbox delivery, recipient authentication results, sign-up template and application OTP sign-in remain unverified. Brevo is out of M1.

- M1 sends French authentication emails in both interface languages. #14 owns FR/EN email internationalisation with #8, including locale selection and a tested French fallback.
- [Resend Free](https://resend.com/pricing) lists 100 emails/day and 3,000/month. [Supabase](https://supabase.com/docs/guides/auth/auth-smtp) documents 30 emails/hour after enabling custom SMTP via Dashboard. Check the actual tied-dev rate limit and Resend plan before sends. Record Site URL and the exact redirect allowlist through an authorized read-only check.
- Remaining hosted acceptance belongs to #14 and invitation acceptance to #17. For a separately authorized smoke test: use an agreed external address, confirm receipt and sender, rendering, substituted code and SPF/DKIM. Keep addresses masked and secrets out of evidence. Separately validate code verification when a suitable client is available. Use the local mail catcher for the synthetic prototype. See [QA checklist](https://github.com/PhilJordan18/Tied/issues/13#issuecomment-7827513956).

## Proposed contract for #14 and #17

Use the existing invitation route and routing decision in [ADR 0001](../decisions/0001-routing.md). When the invited user is signed out, preserve a validated in-app invitation destination. Resolve it against the known invitation route. Reject external destinations and clear the pending intent after successful use or cancellation. OTP verifies identity in the initiating app. Following the restored route displays the invitation. Acceptance is a separate authenticated server action that checks eligibility, expiry and reuse.

Choose explicit Site URL and per-environment redirect allowlists for any email recovery or magic-link flow. In the prototype, use the exact local web origin/path and a throwaway native callback configured on the iOS simulator. Record Android app link settings separately. Agree on deployed HTTPS origins and claimed app links before committing production configuration. Keep privileged keys and SMTP credentials server-side. Any shared Supabase config changes are a separate delivery.

## Unknown and replay

| Check | Status |
| --- | --- |
| Web, cold/warm iPhone, Android | Not run. Android toolchain is also unverified. |
| Templates, mail catcher, resend, expiry and recovery | Not run. Record the exact template used and configured TTL. |
| Signed-out invite, cancel, expired/reused invite and external redirect rejection | Not run. Server-side eligibility must be confirmed before #17 relies on the design. |
| Real SMTP delivery | Resend configured by Philippe and previews checked. A manual send was received in Yahoo spam. End-to-end app authentication and inbox placement are pending. |

The prototype is intended for a fresh temporary app on the Mac, outside the repository, accessible to QA. Test only a positively identified unlinked `tied-test` stack in a temporary workdir, with matching container names and 55321/55322 ports, no parallel operator and synthetic email addressed to the local mail catcher. Stop by project ID. The disk pause is lifted subject to QA verifying local capacity and stack availability on the Mac. No prototype result is claimed. Hosted tied-dev is outside the replay.

**Allowed to store:** versioned settings names, sanitized platform outcomes, commands, dates and synthetic placeholders. Keep OTPs, link tokens, session material, mailbox contents and provider credentials out of committed evidence and logs. Request permissions review before #14/#17 rely on the routing and membership design.

## Deliverability investigation (2026-12-18)

Public DNS returned SPF at `send.nexusvault.dev` and a DKIM public key at `resend._domainkey.nexusvault.dev`. The resolver returned NXDOMAIN for `_dmarc.nexusvault.dev`. These are DNS observations. Yahoo's per-message SPF, DKIM, alignment and DMARC results still need its sanitized Authentication-Results header. Compare the actual Return-Path and DKIM signing domain/selector to the verified Resend entries. Proposed DNS change for Philippe's approval: add one TXT record at `_dmarc.nexusvault.dev` with `v=DMARC1; p=none` if the authoritative zone still has no DMARC record. Leave existing SPF/DKIM in place unless headers or Resend identify a mismatch. Review message placement after propagation. See [Yahoo sender guidance](https://senders.yahooinc.com/best-practices/) and [Resend's Yahoo guide](https://resend.com/guides/email/deliverability/avoid-yahoo-spam-folder).
