internal import IBuddyCore
internal import IBuddyPluginSDK

extension ChatMessage {
    /// The trust and data restriction this message carries.
    ///
    /// A message with attachments is untrusted: the files may have been written by someone else.
    var policy: EffectivePolicy {
        EffectivePolicy(
            trust: containsUntrusted || !attachments.isEmpty ? .untrusted : .trusted, cloudAllowed: cloudAllowed,
            restrictedBy: restrictedBy)
    }

    /// This message labelled with `policy`.
    func labelled(by policy: EffectivePolicy) -> Self {
        var labelled = self
        labelled.cloudAllowed = policy.cloudAllowed
        labelled.restrictedBy = policy.restrictedBy
        labelled.containsUntrusted = policy.trust == .untrusted
        return labelled
    }
}

extension EffectivePolicy {

    /// The strictest policy over the labels of `messages`.
    static func ofHistory(_ messages: [ChatMessage]) -> Self {
        messages.reduce(.initial) { $0.combining($1.policy) }
    }
}
