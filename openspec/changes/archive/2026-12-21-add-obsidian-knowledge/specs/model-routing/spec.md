# Spec Delta

## ADDED Requirements

### Requirement: Images from a tool never move the turn
Images a tool returns SHALL NOT stop the turn or move it to another model. A model that can't read them SHALL get their text and context instead.

#### Scenario: Text-only model reads a note with a photo
- **WHEN** the turn's model can't read images and it reads a note that shows a photo
- **THEN** the turn continues with the same model, which gets the photo's file name and text
