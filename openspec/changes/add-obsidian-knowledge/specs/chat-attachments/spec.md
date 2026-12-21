# Spec Delta

## ADDED Requirements

### Requirement: Text recognition detects the language
Text read from images and from PDF pages without a text layer SHALL be recognized with the language detected from the image itself, never with a language chosen by IBuddy.

#### Scenario: Scanned page in another language
- **WHEN** the user attaches a scanned PDF page that reads "Atenção: o voo de volta é às 14h", while the device language is English
- **THEN** the extracted text contains "Atenção: o voo de volta é às 14h" exactly as printed
