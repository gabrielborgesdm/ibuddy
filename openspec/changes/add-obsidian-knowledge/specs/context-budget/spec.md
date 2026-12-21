# Spec Delta

## ADDED Requirements

### Requirement: Images and text from tools count toward the request
Images and text a tool returns SHALL count toward the request's size when it is fitted to the window of the model serving the turn. When a tool's images don't fit, the agent SHALL drop the images that don't fit, keep their text and context, and tell the model.

#### Scenario: Too many images from a note
- **WHEN** the on-device model reads a note that shows eight images and only two fit in its window
- **THEN** the model gets two images and, for the others, their file names and text, with a note that they were left out
