# Spec Delta

## ADDED Requirements

### Requirement: Text recognition detects the language
Text read from images and from PDF pages without a text layer SHALL be recognized with the language detected from the image itself, never with a language chosen by IBuddy.

#### Scenario: Scanned page in another language
- **WHEN** the user attaches a scanned PDF page that reads "Atenção: o voo de volta é às 14h", while the device language is English
- **THEN** the extracted text contains "Atenção: o voo de volta é às 14h" exactly as printed

### Requirement: A sent file keeps its original
When the user sends a photo or file, IBuddy SHALL keep the original next to the copy prepared for the model, under the same protection, and SHALL delete both with the conversation. Models SHALL only ever receive the prepared copy.

#### Scenario: Original kept, prepared copy sent
- **WHEN** the user sends a 12-megapixel photo with a location and the turn is answered by ChatGPT
- **THEN** ChatGPT receives the 2048 px copy without location, and the original stays on the iPhone until the conversation is deleted
