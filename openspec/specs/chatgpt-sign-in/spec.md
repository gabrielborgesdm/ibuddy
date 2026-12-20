# chatgpt-sign-in Specification

## Purpose

Lets the user sign in with their ChatGPT account so IBuddy can use GPT models on their ChatGPT plan, and covers keeping that session, choosing a model, showing plan usage, and signing out, in the app and for its intents.

## Requirements

### Requirement: The user can sign in with ChatGPT
Settings → Providers SHALL offer a **Continue with ChatGPT** button that opens OpenAI's sign-in in the system's secure browser sheet, never in an embedded web view. When sign-in succeeds and the account allows plan usage, IBuddy SHALL keep the session and show the signed-in account.

#### Scenario: First sign-in succeeds
- **WHEN** a signed-out user taps Continue with ChatGPT, signs in with a Plus account and approves IBuddy
- **THEN** Settings shows the account's email and "Using ChatGPT plan"
- **AND** ChatGPT appears as an available provider

#### Scenario: User cancels the sign-in
- **WHEN** the user closes the sign-in sheet before finishing
- **THEN** nothing is stored, Settings stays signed out, and no error is shown

#### Scenario: User declines on OpenAI's page
- **WHEN** the user declines to let IBuddy use their account on OpenAI's sign-in page
- **THEN** nothing is stored, Settings stays signed out, and it says IBuddy wasn't given access

#### Scenario: Sign-in while offline
- **WHEN** the user taps Continue with ChatGPT while the device is offline
- **THEN** Settings says ChatGPT couldn't be reached, and nothing is stored

### Requirement: A welcome sheet says what using the plan means
After the first sign-in with plan usage for an account, a welcome sheet SHALL say that requests count against the user's ChatGPT plan, that their messages, and what IBuddy's tools find for them, are sent to OpenAI to answer, and that ChatGPT can search the web to answer, with searches run by OpenAI. It SHALL be shown until the user taps Continue, and until then ChatGPT SHALL be unavailable because of missing configuration, so nothing is sent to OpenAI.

#### Scenario: Welcome sheet after the first sign-in
- **WHEN** the user signs in with plan usage for the first time with this account
- **THEN** a welcome sheet explains that requests count against their ChatGPT plan, says that messages and what IBuddy's tools find for them are sent to OpenAI, says that ChatGPT can search the web and OpenAI runs those searches, and links to Manage usage
- **AND** once the user taps Continue, it is not shown again on later sign-ins with the same account, unless IBuddy was reinstalled

#### Scenario: Nothing is sent before the welcome is accepted
- **WHEN** the user closes the welcome sheet without tapping Continue, and then sends a message with ChatGPT as the default provider
- **THEN** nothing is sent to OpenAI
- **AND** the turn stops with a warning that ChatGPT isn't set up yet, offering Open Settings and Answer on-device

### Requirement: A session belongs to one account and one install
A sign-in with a different account SHALL use nothing stored for the previous account. A new install SHALL start signed out, even when an earlier install left a session in the Keychain.

#### Scenario: Signing in with a different account
- **WHEN** a user who signed out signs in again with a different ChatGPT account
- **THEN** Settings shows the new account's email, the model is that account's default, and the welcome sheet is shown again
- **AND** nothing stored for the previous account is used

#### Scenario: Reinstalled app starts signed out
- **WHEN** IBuddy is deleted and installed again on a device where the user was signed in
- **THEN** IBuddy starts signed out, and the ChatGPT tokens left from the earlier install are deleted

### Requirement: Only accounts that can share their plan are used
IBuddy SHALL use a ChatGPT session only while the account allows plan usage. If the account isn't eligible, for example after its plan ends or when OpenAI refuses it, IBuddy SHALL delete the session, SHALL report ChatGPT as unavailable because the plan isn't eligible, and SHALL explain why. The turn scenarios here use the initial routing mode.

#### Scenario: Free account signs in
- **WHEN** a user signs in with a ChatGPT Free account and approves IBuddy
- **THEN** the sign-in succeeds like any other account, the session is kept, and Settings shows the signed-in account with no message about the plan

#### Scenario: Plan ends after sign-in
- **WHEN** a signed-in user's plan no longer allows plan usage, and a turn uses ChatGPT
- **THEN** the stored session is deleted, and Settings explains that the ChatGPT plan doesn't include IBuddy
- **AND** the turn stops with a warning that the ChatGPT plan doesn't include IBuddy, offering Answer on-device and no Sign in

### Requirement: Sign-in needs permission to use the plan
If the user didn't grant plan usage during sign-in, IBuddy SHALL keep no session, SHALL treat ChatGPT as signed out, and SHALL explain that IBuddy needs permission to use the plan.

#### Scenario: Plan usage not granted
- **WHEN** the sign-in returns without permission to use the plan
- **THEN** Settings explains that IBuddy needs permission to use the plan, and no session is kept

### Requirement: The session stays signed in across launches and intents
A ChatGPT session SHALL survive relaunches and SHALL be usable when IBuddy runs from Siri, the Action Button or Shortcuts, including while the device is locked after its first unlock. The access token SHALL be renewed before it expires, without the user doing anything. When OpenAI rejects an access token that IBuddy still considered valid, IBuddy SHALL renew the session once and send the request again once before treating the session as signed out.

#### Scenario: Session survives a relaunch
- **WHEN** a signed-in user quits and reopens IBuddy
- **THEN** Settings still shows them signed in, and the next turn can use ChatGPT

#### Scenario: Expired access token is renewed
- **WHEN** a turn starts more than an hour after the last renewal
- **THEN** the session is renewed before the request, and the turn is served by ChatGPT

#### Scenario: Two turns renew at the same time
- **WHEN** two turns in different conversations need a renewed token at the same moment
- **THEN** the session is renewed only once, and both turns use the renewed token

#### Scenario: Rejected access token is renewed once
- **WHEN** OpenAI rejects an access token that hasn't expired yet, and the session can still be renewed
- **THEN** the session is renewed, the request is sent again once with the new token, and the turn is served by ChatGPT

#### Scenario: Siri uses the ChatGPT default
- **WHEN** ChatGPT is the default provider and the user asks IBuddy through Siri to remind them to buy milk
- **THEN** the request is served by ChatGPT, and the reminder is confirmed and added as it is in the app

#### Scenario: Siri uses ChatGPT while the iPhone is locked
- **WHEN** ChatGPT is the default provider, the iPhone is locked but has been unlocked since it started, and the user asks IBuddy through Siri
- **THEN** IBuddy reads the session, renews it if needed, and the request is served by ChatGPT

### Requirement: A session that can't be renewed signs the user out
When OpenAI refuses to renew a session, because it expired, was revoked, or the app was disconnected in ChatGPT's settings, IBuddy SHALL delete the stored session, treat ChatGPT as signed out, and tell the user to sign in again. ChatGPT SHALL stay the default provider. A failed renewal for any other reason, such as being offline, SHALL keep the session. The turn scenarios here use the initial routing mode.

#### Scenario: Refresh token expired
- **WHEN** the user hasn't used IBuddy for more than 30 days and a turn tries to use ChatGPT
- **THEN** the stored session is deleted, and Settings shows "Signed out: sign in again"
- **AND** the turn stops with a warning to sign in again, offering Sign in and Answer on-device
- **AND** ChatGPT stays the default provider

#### Scenario: Renewal fails while offline
- **WHEN** the access token needs renewing and the device is offline
- **THEN** the session is kept
- **AND** the turn stops with a warning that ChatGPT can't be reached, offering Retry and Answer on-device

### Requirement: The user picks a ChatGPT model
When signed in, Settings SHALL list the models the account can use and let the user pick one. The first sign-in with an account SHALL pick a default from that list. The model picked in Settings SHALL be the one new conversations save when they start on ChatGPT, and the one a one-turn offer of ChatGPT uses outside ChatGPT conversations; a conversation that already saved a model SHALL keep it.

#### Scenario: Pick a model
- **WHEN** the user picks a different ChatGPT model in Settings
- **THEN** the next ChatGPT turn that doesn't name a model, such as the first turn of a new conversation, uses that model

#### Scenario: Picking in Settings keeps a conversation's model
- **WHEN** a conversation saved one ChatGPT model and the user picks a different ChatGPT model in Settings
- **THEN** that conversation's next turn still uses its saved model, and a conversation started afterwards uses the newly picked one

### Requirement: The model list stays current
The model list SHALL be read after each sign-in, once after each launch while signed in, and each time Settings → Providers opens. If OpenAI rejects a model in a turn, IBuddy SHALL reread the list, select its default for Settings, keep the conversation's model, and stop the turn saying the model is gone, offering Retry and the next available provider. While no model can be chosen, ChatGPT SHALL be unavailable because of missing configuration. The turn scenarios here use the initial routing mode.

#### Scenario: Chosen model is no longer offered
- **WHEN** the saved model no longer appears in the account's model list
- **THEN** Settings selects the default model from the list and says the previous one is no longer available

#### Scenario: Chosen model is rejected during a turn
- **WHEN** a ChatGPT turn starts and OpenAI rejects the chosen model as unknown
- **THEN** the model list is read again and its default is selected
- **AND** the turn stops with a warning that the model is no longer available, offering Retry and Answer on-device

#### Scenario: A conversation keeps a model OpenAI rejects
- **WHEN** a conversation's saved ChatGPT model is still in the cached list but OpenAI rejects it as unknown during a turn
- **THEN** the conversation's model is not changed, its title shows "No longer offered", and the warning points to the model menu at the top of the conversation
- **AND** choosing another model there and tapping Retry answers the message with it

#### Scenario: Model list can't be read after sign-in
- **WHEN** sign-in succeeds but the model list can't be read, and no model was chosen before
- **THEN** the session is kept, and ChatGPT is unavailable with a reason that says to open Settings
- **AND** the list is read again the next time Settings → Providers opens or IBuddy launches

### Requirement: ChatGPT is offered as the default only while signed in
Settings SHALL list ChatGPT as a choice for the default provider only while the user is signed in. If ChatGPT is already the default when the session ends without the user signing out, it SHALL stay listed and marked as signed out.

#### Scenario: Signed out ChatGPT can't be made the default
- **WHEN** the user is signed out of ChatGPT and opens the default provider choice
- **THEN** ChatGPT isn't offered

### Requirement: Plan usage is visible and manageable
While signed in, Settings SHALL show "Using ChatGPT plan" next to the model picker and a **Manage usage** link to the user's ChatGPT usage settings.

#### Scenario: Manage usage opens ChatGPT settings
- **WHEN** the user taps Manage usage
- **THEN** the ChatGPT usage settings page opens in the browser

### Requirement: The user can sign out
**Sign out** SHALL revoke the session at OpenAI, delete everything stored for it, and treat ChatGPT as signed out from the next turn. If ChatGPT was the default provider, the default SHALL be cleared, which Settings shows as "Automatic". Signing out SHALL complete on the device even when revoking fails.

#### Scenario: Sign out
- **WHEN** a signed-in user taps Sign out and confirms
- **THEN** the session is revoked at OpenAI and deleted from the device
- **AND** Settings shows the Continue with ChatGPT button, and the default provider shows "Automatic"

#### Scenario: Sign out while offline
- **WHEN** the user signs out while the device is offline
- **THEN** the session is deleted from the device, and Settings shows the user signed out

### Requirement: ChatGPT settings say that ChatGPT can search the web
While signed in, the ChatGPT section of Settings SHALL say that ChatGPT can search the web to answer, and that OpenAI runs those searches.

#### Scenario: Settings mention web search
- **WHEN** the user opens Settings → Providers while signed in to ChatGPT
- **THEN** the ChatGPT section says that ChatGPT can search the web to answer, and that OpenAI runs those searches
