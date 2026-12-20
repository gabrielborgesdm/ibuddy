# Spec Delta

## MODIFIED Requirements

### Requirement: The user can attach images and files from the composer
The composer SHALL offer a menu to add attachments from the photo library, the camera and Files, and SHALL accept pasted and dropped images and files. Each attachment SHALL appear above the field before sending, named and with a way to remove it. A message MAY be sent with attachments and no text.

#### Scenario: Attach a photo
- **WHEN** the user taps the add button, chooses Photos and picks one photo
- **THEN** a thumbnail of the photo appears above the composer's field with a remove control
- **AND** the send control is enabled even though the field is empty

#### Scenario: A photo shows while it loads
- **WHEN** the user picks several photos from the library and they take a moment to load
- **THEN** each appears above the field at once, showing that it is being prepared, and the send control waits for them
- **AND** removing one before it has loaded stops loading it, and nothing of it is kept

#### Scenario: Attach a file from Files
- **WHEN** the user chooses Files and picks a PDF named "lease.pdf"
- **THEN** a chip with a document icon, "lease.pdf" and its size appears above the field

#### Scenario: Paste an image into the field
- **WHEN** the user pastes a copied image into the composer's field
- **THEN** the image is added as an attachment named "Pasted image" instead of being inserted as text

#### Scenario: Paste an image from the add menu
- **WHEN** the clipboard holds an image
- **THEN** the add menu offers Paste Image, and choosing it adds the image as an attachment named "Pasted image" without a paste permission prompt

#### Scenario: Drop a file on the composer
- **WHEN** the user drags a PDF from another app onto the composer
- **THEN** the PDF is attached as if it had been picked from Files
- **AND** the temporary copy the drop made is deleted once it has been read, or once it is turned down, and any copy left by a drop that never finished is deleted at the next launch

#### Scenario: Attachments without a file name are named
- **WHEN** the user attaches two photos from the library and one from the camera
- **THEN** they are named "Photo 1", "Photo 2" and "Camera photo", and VoiceOver reads each name with a Remove action

#### Scenario: Remove an attachment before sending
- **WHEN** the user has attached two files and taps remove on the first
- **THEN** only the second file remains, and only it is sent with the message

#### Scenario: Camera access is denied
- **WHEN** the user chooses Camera and has denied IBuddy camera access
- **THEN** the composer shows that camera access is off, with an action that opens Settings
- **AND** nothing is attached

#### Scenario: Picking is cancelled
- **WHEN** the user opens Files and cancels without choosing
- **THEN** nothing is attached and the draft text is unchanged
