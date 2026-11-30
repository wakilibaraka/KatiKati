# UsageLimitsKit in KatiKati

Source: [Usage Limit Viewer Mobile](https://github.com/ZepiGit/Usage-Limit-Viewer-Mobile/tree/c239237584634767c8c91c2e3c71a1e369b35f81/ios/UsageLimitsKit), commit `c239237584634767c8c91c2e3c71a1e369b35f81`. See the accompanying MIT license.

The macOS app uses the local account and credit stores, parsers, authentication flows, and sync engines. KatiKati keeps presentation state in-process and omits mobile widget publication. The package adds local, nonsynchronizing macOS login Keychain support, a loopback-ready callback, and support for local account labels.

API-key connectors are available in the account sheet. Browser and device-code connectors require provider authorization for the client identity and endpoints shipped by KatiKati. `KatiKatiAuthorizedAIProviderSignIns` is a release Info.plist array of authorized provider IDs. Add an ID only after reviewing the actual registration and verifying sign-in, quota read, and refresh with the shipped client. The default build enables no OAuth registrations.

Antigravity also reads its approved Google installed-app registration from `KatiKatiAntigravityClientID` and `KatiKatiAntigravityClientSecret` in the built Info.plist. Supply those values through the release environment so they stay outside source control.
