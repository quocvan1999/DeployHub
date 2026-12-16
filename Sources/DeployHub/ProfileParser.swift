import Foundation

struct PublishProfile {
    let appName: String
    let credentials: Credentials
}

enum ProfileError: LocalizedError {
    case invalidXML
    case missingMSDeploy
    case missingFields

    var errorDescription: String? {
        switch self {
        case .invalidXML: return "File không phải publish profile hợp lệ."
        case .missingMSDeploy: return "Không tìm thấy block MSDeploy trong profile."
        case .missingFields: return "Profile thiếu userName hoặc userPWD."
        }
    }
}

/// Đọc block MSDeploy của publish profile. userName có dạng "$<tên-app>".
enum ProfileParser {
    static func parse(_ data: Data) throws -> PublishProfile {
        let delegate = MSDeployFinder()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else { throw ProfileError.invalidXML }
        guard let attrs = delegate.attributes else { throw ProfileError.missingMSDeploy }

        let user = (attrs["userName"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let password = attrs["userPWD"] ?? ""
        let appName = user.hasPrefix("$") ? String(user.dropFirst()) : user
        guard !appName.isEmpty, !password.isEmpty else { throw ProfileError.missingFields }

        return PublishProfile(appName: appName, credentials: Credentials(user: user, password: password))
    }
}

private final class MSDeployFinder: NSObject, XMLParserDelegate {
    var attributes: [String: String]?

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String]
    ) {
        if attributes == nil, elementName == "publishProfile", attributeDict["publishMethod"] == "MSDeploy" {
            attributes = attributeDict
        }
    }
}
