# Spec Delta

## ADDED Requirements

### Requirement: Images and text from tools count toward the request
Images and text a tool returns SHALL count toward the request's size when it is fitted to the window of the model serving the turn. When a tool's images don't fit, the agent SHALL drop the images that don't fit, keep their text and context, and tell the model.

#### Scenario: Too many images from a note
- **WHEN** the on-device model reads a note that shows eight images and they don't fit in its window
- **THEN** the model gets, instead of the images, each one's file name, the note that shows it and the text read from it, before any text is cut
