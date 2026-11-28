import Foundation
import CExpat

struct LibraryError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

// ES-DE settings and older gamelists can have multiple top-level elements.
// Expat gives us byte offsets so a stats update never reserializes other metadata.
final class Element {
    let name: String
    var attributes: [String: String] = [:]
    var text = ""
    var children: [Element] = []
    var begin = 0
    var closing = 0
    var end = 0

    init(_ name: String) { self.name = name }
    subscript(_ key: String) -> String? { child(key)?.text }
    func child(_ key: String) -> Element? { children.first { $0.name == key } }
}

final class ESXML {
    private let parser: XML_Parser
    private var stack: [Element] = []
    private var consumeElement: ((Element) -> Void)?
    private let prefix = "<esfragment>"

    private init() throws {
        guard let parser = XML_ParserCreate("UTF-8") else { throw LibraryError("Couldn’t allocate the XML reader.") }
        self.parser = parser
    }

    deinit { XML_ParserFree(parser) }

    static func read(_ url: URL) throws -> Element {
        do { return try parse(Data(contentsOf: url)) }
        catch { throw LibraryError("\(url.path)\n\(error.localizedDescription)") }
    }

    static func forEachTopLevel(in url: URL, _ consume: @escaping (Element) -> Void) throws {
        let reader = try ESXML()
        reader.consumeElement = consume
        _ = try reader.document(Data(contentsOf: url, options: .mappedIfSafe))
    }

    static func parse(_ input: Data) throws -> Element {
        let reader = try ESXML()
        return try reader.document(input)
    }

    private func document(_ input: Data) throws -> Element {
        let root = Element("document")
        stack = [root]
        XML_SetUserData(parser, Unmanaged.passUnretained(self).toOpaque())
        XML_SetStartDoctypeDeclHandler(parser) { context, _, _, _, _ in
            let reader = Unmanaged<ESXML>.fromOpaque(context!).takeUnretainedValue()
            XML_StopParser(reader.parser, 0)
        }
        XML_SetElementHandler(parser, { context, name, attributes in
            let reader = Unmanaged<ESXML>.fromOpaque(context!).takeUnretainedValue()
            let node = Element(String(cString: name!))
            node.begin = Int(XML_GetCurrentByteIndex(reader.parser)) - reader.prefix.utf8.count
            var i = 0
            while let key = attributes?[i], let value = attributes?[i + 1] {
                node.attributes[String(cString: key)] = String(cString: value)
                i += 2
            }
            reader.stack.last?.children.append(node)
            reader.stack.append(node)
        }, { context, _ in
            let reader = Unmanaged<ESXML>.fromOpaque(context!).takeUnretainedValue()
            guard let node = reader.stack.popLast() else { return }
            node.closing = Int(XML_GetCurrentByteIndex(reader.parser)) - reader.prefix.utf8.count
            node.end = node.closing + Int(XML_GetCurrentByteCount(reader.parser))
            if reader.stack.count == 2, let consume = reader.consumeElement {
                consume(node)
                reader.stack.last?.children.removeLast()
            }
        })
        XML_SetCharacterDataHandler(parser) { context, bytes, length in
            guard let bytes, length > 0 else { return }
            let reader = Unmanaged<ESXML>.fromOpaque(context!).takeUnretainedValue()
            let buffer = UnsafeRawBufferPointer(start: bytes, count: Int(length))
            reader.stack.last?.text += String(decoding: buffer, as: UTF8.self)
        }

        var data = input
        var skip = data.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0
        if data.dropFirst(skip).starts(with: "<?xml ".utf8),
           let stop = data.range(of: Data("?>".utf8)) { skip = stop.upperBound }
        if skip > 0 { data.replaceSubrange(0..<skip, with: repeatElement(UInt8(32), count: skip)) }
        func feed(_ chunk: Data, final: Bool = false) throws {
            guard chunk.count < Int(Int32.max) else { throw LibraryError("XML file is too large.") }
            let status = chunk.withUnsafeBytes { bytes in
                XML_Parse(parser, bytes.bindMemory(to: CChar.self).baseAddress, Int32(bytes.count), final ? 1 : 0)
            }
            guard status == XML_STATUS_OK else {
                throw LibraryError("XML line \(XML_GetCurrentLineNumber(parser)): \(String(cString: XML_ErrorString(XML_GetErrorCode(parser))))")
            }
        }
        try feed(Data(prefix.utf8))
        try feed(data)
        try feed(Data("</esfragment>".utf8), final: true)
        return root.children[0]
    }
}

