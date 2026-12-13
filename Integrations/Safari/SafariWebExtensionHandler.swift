import SafariServices

final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        let output = NSExtensionItem()
        var result: [String: Any] = [:]
        if let item = context.inputItems.first as? NSExtensionItem,
           let message = item.userInfo?[SFExtensionMessageKey],
           let folder = MediaWire.safariFolder,
           let bytes = try? JSONSerialization.data(withJSONObject: message), bytes.count < 65536,
           let response = try? MediaWire.exchange(bytes, folder: folder),
           let command = try? JSONSerialization.jsonObject(with: response) as? [String: Any] {
            result = command
        }
        output.userInfo = [SFExtensionMessageKey: result]
        context.completeRequest(returningItems: [output])
    }
}
