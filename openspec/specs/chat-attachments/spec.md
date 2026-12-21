# chat-attachments Specification

## Purpose
Lets the user attach images and files to a chat message, prepares them on the device, keeps them with the conversation, and sends each model only what it can read.

## Requirements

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

### Requirement: Only supported files within the limits are accepted
IBuddy SHALL accept images (HEIC, JPEG, PNG, GIF, WebP), PDF, plain text, Markdown, source code, CSV, TSV, JSON, RTF, DOCX, XLSX and PPTX. A message SHALL hold at most 10 attachments, each at most 25 MB. A file outside these rules SHALL NOT be attached, and the composer SHALL say why.

#### Scenario: Unsupported file type
- **WHEN** the user picks a Keynote presentation from Files
- **THEN** it is not attached, and the composer says this file type can't be attached yet

#### Scenario: File too large
- **WHEN** the user picks a 40 MB PDF
- **THEN** it is not attached, and the composer says files can be at most 25 MB

#### Scenario: Too many attachments
- **WHEN** a draft already has 10 attachments and the user pastes another image
- **THEN** the image is not attached, and the composer says a message can have at most 10 attachments

#### Scenario: Photo picker stops at the limit
- **WHEN** a draft has 8 attachments and the user opens Photos
- **THEN** the picker lets the user select at most 2 photos
- **AND** once the draft has 10, the add menu's rows are dimmed and can't be chosen

### Requirement: Attachments are prepared on the device before sending
Each attachment SHALL be prepared on the device: images downscaled to at most 2048 pixels on their longest side, and text extracted from documents. While an attachment is being prepared, it SHALL show progress and the message SHALL NOT be sent. An attachment that can't be prepared SHALL show an error and SHALL NOT be sent.

#### Scenario: Large photo is downscaled
- **WHEN** the user attaches a 4032 × 3024 photo and sends it
- **THEN** the image sent to the model is at most 2048 pixels on its longest side

#### Scenario: Send waits for preparation
- **WHEN** a large PDF named "lease.pdf" is still being read
- **THEN** its chip shows progress, the send control is disabled, and its VoiceOver hint says it is waiting for lease.pdf
- **AND** the send control is enabled once the PDF is ready

#### Scenario: Damaged file
- **WHEN** the user attaches a PDF that can't be opened
- **THEN** its chip shows that it couldn't be read, with remove as the only action
- **AND** the message can't be sent until it is removed

### Requirement: Text is extracted from documents on the device
IBuddy SHALL extract text from every supported document on the device, without a network request. PDF pages with no text layer SHALL be read with on-device text recognition. Spreadsheet cells SHALL keep their sheet and row structure, and presentation text SHALL keep its slide order.

#### Scenario: Summarize a PDF
- **WHEN** the user attaches a text PDF and asks "summarize this PDF"
- **THEN** the model receives the PDF's text and the answer summarizes it

#### Scenario: Scanned PDF
- **WHEN** the user attaches a PDF made of scanned pages with no text layer
- **THEN** the model receives the text recognized on the pages

#### Scenario: Word document
- **WHEN** the user attaches a DOCX file
- **THEN** the model receives the document's paragraphs in order

#### Scenario: Spreadsheet keeps its structure
- **WHEN** the user attaches an XLSX file with two sheets
- **THEN** the model receives each sheet's name followed by its rows, with cells separated in a consistent way

#### Scenario: A file built to expand is cut short
- **WHEN** the user attaches a spreadsheet that names cells far outside a real sheet, or lists the same sheet thousands of times
- **THEN** IBuddy reads it without crashing or running out of memory: cells past the last real column are left out, each part is read once, and the archive stops expanding at its limit

#### Scenario: Document with no text
- **WHEN** the user attaches a PDF that has no text and whose pages contain no readable text
- **THEN** the chip says no text was found, and the message can still be sent with the file named but empty

### Requirement: Sent messages show their attachments
A sent user message SHALL show its images as thumbnails and its files as chips with name and type, above its bubble and aligned with it, in the order they were attached. Tapping one SHALL open a preview of the copy IBuddy stored. They SHALL be shown the same way after the app is relaunched.

#### Scenario: Thumbnail in the conversation
- **WHEN** the user sends a photo with "what's in this screenshot?"
- **THEN** the user's message shows the photo's thumbnail above the text

#### Scenario: Open a sent file
- **WHEN** the user taps the chip of a PDF in a sent message
- **THEN** a preview of the PDF opens

#### Scenario: Message with only attachments
- **WHEN** the user sends two photos with no text
- **THEN** the message shows the two thumbnails on the trailing side, with no empty bubble

#### Scenario: Message with ten images
- **WHEN** the user sends ten photos
- **THEN** all ten are reachable in the message as a strip that scrolls sideways, and VoiceOver reads each one

#### Scenario: Stored copy is missing
- **WHEN** a sent attachment's stored copy no longer exists
- **THEN** its thumbnail or chip shows "No longer available", tapping it opens nothing, and VoiceOver reads its name followed by "no longer available", not as a button

#### Scenario: Long file name at the largest text size
- **WHEN** a sent PDF has a long name and the text size is the largest accessibility size
- **THEN** its chip keeps a fixed width and the name wraps onto as many lines as it needs, instead of running off the screen in one line

#### Scenario: Attachments survive relaunch
- **WHEN** a conversation has a message with an image and a PDF, and the app is relaunched
- **THEN** reopening the conversation shows the thumbnail and the chip, and both still open

### Requirement: Images go only to models that can read them
Images SHALL be sent only to a model that declares it can read images. When the current message has images and the turn's model can't read them, the turn SHALL stop before anything is sent, say that this model can't see images, and offer a model that can, if one is available. Earlier images in the history SHALL be described as an omitted image to a model that can't read them, without stopping.

#### Scenario: What's in this screenshot
- **WHEN** the conversation's model can read images and the user sends a screenshot with "what's in this screenshot?"
- **THEN** the model receives the image and the answer describes it

#### Scenario: Model can't read images
- **WHEN** the conversation's model can't read images, ChatGPT is signed in, and the user sends a photo
- **THEN** no request is sent, and the turn stops with a warning that this model can't see images, offering Answer with ChatGPT

#### Scenario: Images sent when no model can read them
- **WHEN** a message with a photo was sent while a model could read it, and by the time the turn starts no available model can
- **THEN** the turn stops with a warning that no model can see images right now, with no offer and no Retry
- **AND** sending a new message without the photo answers it, and the earlier warning stays only as a note

#### Scenario: Earlier image with a model that can't read images
- **WHEN** an earlier message has an image, the user switches the conversation to a model that can't read images, and sends a text message
- **THEN** the turn is answered, and the model receives a note that an image was omitted in place of the earlier image

#### Scenario: Composer warns before sending
- **WHEN** a photo is attached and the conversation's model can't read images
- **THEN** the composer shows a notice that this model can't see images, with an action to switch to one that can when one is available
- **AND** the send control stays enabled, and its VoiceOver hint says that sending will stop

#### Scenario: Switching from the notice says what moves to OpenAI
- **WHEN** the conversation's model is on-device, a photo is attached that it can't see, and the user taps the notice's switch action
- **THEN** IBuddy asks to confirm, saying that earlier messages and attachments in this conversation will be sent to OpenAI
- **AND** after confirming, the title shows the ChatGPT model, and this conversation's next turns use it

#### Scenario: A dismissed notice stays dismissed until the draft changes
- **WHEN** the composer shows that the model can't see the attached images and the user dismisses the notice
- **THEN** it doesn't show again until an image is added or removed or the conversation's model changes

#### Scenario: Image whose stored copy is missing
- **WHEN** an earlier message's image no longer has a stored copy and the user sends a new message
- **THEN** the turn is answered, and the model receives a note that the attachment is no longer available in its place

### Requirement: Images that don't fit the model are caught before sending
When the current message has more images than the turn's model can take within its context window, the composer SHALL warn before sending, saying how many it takes. A sent message SHALL stop the turn before anything is sent, say how many images the model can take, and offer a model that can take them, if one is available, instead of failing with a generic "context too long" error.

#### Scenario: Too many images for the on-device model
- **WHEN** the conversation's model is on-device, it can read images, and the user attaches more photos than it can take
- **THEN** the composer says how many images this model takes and how many to remove, with an action to switch to a model that can take them when one is available

#### Scenario: The image limit doesn't change while typing
- **WHEN** the composer says how many images the model takes and the user types a message
- **THEN** the number and the notice stay the same while they type

#### Scenario: Sending too many images stops the turn
- **WHEN** the user sends more images than the conversation's model can take, and ChatGPT is signed in and can take them
- **THEN** no request is sent, and the turn stops with a warning saying how many images this model can take, offering Answer with ChatGPT

#### Scenario: A stopped image turn is answered by a new message
- **WHEN** a turn stopped because its images didn't fit any model, with no offer, and the user sends a new message with fewer images
- **THEN** the new message is answered, and the earlier warning stays only as a note

### Requirement: A draft no model can answer can't be sent
When no available, allowed model can read the draft's images, or take as many as it has, the composer SHALL say so and SHALL NOT let the message be sent until enough images are removed. The send control's VoiceOver hint SHALL say what to remove.

#### Scenario: No model can read images
- **WHEN** no available model can read images and the user attaches a photo
- **THEN** the composer says that no model can see images right now, the send control is disabled, and its VoiceOver hint says to remove the images to send

#### Scenario: No model can take that many images
- **WHEN** the draft has more images than any available model can take
- **THEN** the composer says how many to remove, the send control is disabled, and its VoiceOver hint says how many images to remove to send

#### Scenario: Notice in a conversation that stays on-device
- **WHEN** the conversation stays on-device, the on-device model can't see images, and the user attaches a photo
- **THEN** the composer says the on-device model can't see images without offering a cloud model, and the send control is disabled until the photo is removed

### Requirement: The composer says who will receive attachments
While the draft has attachments and the message will be answered by a cloud model, whether the conversation's model or one that routing will move the message to, the attachment tray SHALL say which provider they will be sent to. It SHALL say nothing when the message stays on the device.

#### Scenario: Attachments for ChatGPT
- **WHEN** the conversation's model is a ChatGPT model and the user attaches a PDF
- **THEN** the tray shows "Sent to ChatGPT (OpenAI)"

#### Scenario: Attachments on-device
- **WHEN** the conversation's model is on-device and the user attaches a PDF
- **THEN** the tray shows no destination note

#### Scenario: Images that routing will move to ChatGPT
- **WHEN** the routing mode is "Preferred, then on-device, then others", the conversation's model is on-device and can't see images, ChatGPT is signed in, and the user attaches a photo
- **THEN** the tray shows "Sent to ChatGPT (OpenAI)", and the composer says the ChatGPT model will answer this message instead of warning that sending will stop

### Requirement: Attachments to a conversation that stays on the device stay on the device
In a conversation whose content can't leave the device, attachments SHALL be sent only to the on-device model, and the model picker SHALL NOT offer a cloud model.

#### Scenario: Attachment in a conversation with restricted data
- **WHEN** a conversation stays on-device because it holds content marked `cloudAllowed = false`, and the user attaches a PDF and sends a message
- **THEN** the PDF's text is sent only to the on-device model, and no request is sent to a cloud provider

### Requirement: Attachments are deleted with their conversation
The copies IBuddy keeps of a conversation's attachments SHALL be deleted when the conversation is deleted, and attachments removed from a draft or left in an unsent draft SHALL be deleted when the conversation is left. Copies left behind because the app quit with an unsent draft SHALL be deleted the next time the app launches.

#### Scenario: Deleting a conversation deletes its files
- **WHEN** the user deletes a conversation that has a sent image and a sent PDF
- **THEN** IBuddy keeps no copy of either file

#### Scenario: Unsent draft attachments are discarded
- **WHEN** the user attaches a photo, doesn't send it, and leaves the conversation
- **THEN** IBuddy keeps no copy of the photo

#### Scenario: New conversation with only a draft attachment
- **WHEN** the user starts a new conversation, attaches a PDF, and leaves without sending
- **THEN** no empty conversation appears in history, and IBuddy keeps no copy of the PDF

#### Scenario: Draft left behind when the app quits
- **WHEN** an existing conversation has an unsent attached photo and the app is force-quit
- **THEN** after the next launch IBuddy keeps no copy of that photo, and the conversation's sent attachments are still there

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
