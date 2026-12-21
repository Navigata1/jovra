# ADR-0032: Sign in with Apple is off for the iPhone v1

Status: Accepted. Decided by the founder on 2026-12-20. Answers open question 1 of `docs/spec/screens.md` §6.
Implemented by T63 (issue #667, release plan item W2-07).

## Context

T18 built "Continue with Apple" on Welcome behind the `JOVRA_APPLE_SIGN_IN_ENABLED` build setting, with the
`com.apple.developer.applesignin` entitlement always present. In v1 it can only pre-fill a first name and keep
Apple's user identifier on the iPhone: there is no server (ADR-0002), and nothing in the app needs an identity.

Welcome already promises "No account needed". An app that offers account creation must also offer in-app account
deletion (App Review guideline 5.1.1(v)). For Sign in with Apple that includes revoking the user's tokens through
Apple's REST API, which needs a server-held client secret that the client may not carry (CLAUDE.md hard rule 5).
Keeping the button would add a sign-out and deletion flow for a feature with no function.

## Decision

1. **Welcome has no Apple option.** `JOVRA_APPLE_SIGN_IN_ENABLED = NO` in `ios/Config/Jovra.xcconfig`, for Debug and
   Release. Welcome shows "Get started" and "Explore a demo" only, with no gap where the Apple button was.
2. **No entitlement, no capability.** `com.apple.developer.applesignin` is removed from `ios/project.yml` and
   `ios/Jovra/Resources/Jovra.entitlements`, so no build carries it. The App ID must not enable the Sign in with
   Apple capability in the developer portal (a founder action).
3. **The app never calls AuthenticationServices** with the setting off: no credential-state check at launch and no
   `ASAuthorizationController`. `PlayerProfileModel.checkAppleCredential` returns before reading the Keychain.
4. **Settings shows "No account needed"** in the Account row (W2-01, which reads the same setting).
5. **Existing data is kept.** A profile saved with `account: apple` by an earlier build loads unchanged and is
   never rewritten or deleted at launch. "Delete all JOVRA data" (W2-02) removes it with the stored Apple
   identifier, as it does today.
6. **The code stays.** The Sign in with Apple client, button, model paths and their unit tests stay compiled and
   tested with the setting injected on. UI tests assert that the button is absent in the default build.

## Re-enabling it later

In this order, and not before a feature needs an identity:

1. Set `JOVRA_APPLE_SIGN_IN_ENABLED = YES` in `ios/Config/Jovra.xcconfig`.
2. Restore `com.apple.developer.applesignin: [Default]` in `ios/project.yml` (it regenerates the entitlements file)
   and enable the capability on the App ID.
3. Before shipping it: build a sign-out, and in-app account deletion that revokes Apple tokens through a server
   (guideline 5.1.1(v)). Update `scripts/ios/check-build-config.sh`, this ADR and the store review notes.

## Consequences

- The App Store build has no Sign in with Apple entitlement, so App Review needs no account deletion flow for it.
- Profile data written by earlier test builds keeps working; nothing migrates it.
- `-appleSignIn` remains a launch-harness argument. With the setting off it has no visible effect.
