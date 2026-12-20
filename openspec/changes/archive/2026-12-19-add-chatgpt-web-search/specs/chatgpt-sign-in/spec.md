# Spec Delta

## MODIFIED Requirements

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

## ADDED Requirements

### Requirement: ChatGPT settings say that ChatGPT can search the web
While signed in, the ChatGPT section of Settings SHALL say that ChatGPT can search the web to answer, and that OpenAI runs those searches.

#### Scenario: Settings mention web search
- **WHEN** the user opens Settings → Providers while signed in to ChatGPT
- **THEN** the ChatGPT section says that ChatGPT can search the web to answer, and that OpenAI runs those searches
