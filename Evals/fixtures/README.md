# Fixtures

Files that scenarios attach to a message (`user with image dog.jpg: …`). They are read from this directory.

- `dog.jpg`: "A picture of a puppy american shepherd dog.jpg" from Wikimedia Commons, released under CC0 (public domain dedication). Downscaled to 640 pixels on its long side.
- `vault/`: a made-up Obsidian vault for the notes scenarios, the retrieval eval and the Obsidian plugin's tests. Every note, PDF and picture in it is invented. The generated files (the 500-line code block, the 40-column table, the CRLF note, the 80-character title, the PDFs and the pictures) are written by `scripts/fixture-vault/make-fixture-vault.swift`; the rest is written by hand. It is read-only: nothing in it is ever changed. Names with decomposed accents (NFD) are made at run time by the tests, because Git and some file systems normalise them.
