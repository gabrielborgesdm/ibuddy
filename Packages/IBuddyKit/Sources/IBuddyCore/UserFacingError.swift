/// An error whose explanation is a string in the String Catalog of the module that shows it.
///
/// The error only names the key; the screen that shows it looks the key up in its own catalog, so the text is
/// translated where it is read and nothing here depends on a bundle.
public protocol UserFacingError: Error {
    /// The String Catalog key of the explanation, such as `error.file.inCloud`.
    var userMessageKey: String { get }
}
