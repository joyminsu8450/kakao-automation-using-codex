import Foundation
import AppKit
import ApplicationServices

func attr(_ element: AXUIElement, _ name: String) -> AnyObject? {
    var value: CFTypeRef?
    let err = AXUIElementCopyAttributeValue(element, name as CFString, &value)
    guard err == .success else { return nil }
    return value
}

func strAttr(_ element: AXUIElement, _ name: String) -> String? {
    if let s = attr(element, name) as? String {
        return s
    }
    if let n = attr(element, name) as? NSNumber {
        return n.stringValue
    }
    return nil
}

func children(_ element: AXUIElement) -> [AXUIElement] {
    for key in [kAXChildrenAttribute as String, kAXContentsAttribute as String] {
        if let arr = attr(element, key) as? [AXUIElement], !arr.isEmpty {
            return arr
        }
    }
    return []
}

func frame(of element: AXUIElement) -> CGRect? {
    guard
        let positionValue = attr(element, kAXPositionAttribute as String),
        let sizeValue = attr(element, kAXSizeAttribute as String),
        CFGetTypeID(positionValue) == AXValueGetTypeID(),
        CFGetTypeID(sizeValue) == AXValueGetTypeID()
    else {
        return nil
    }

    let axPosition = positionValue as! AXValue
    let axSize = sizeValue as! AXValue
    var point = CGPoint.zero
    var size = CGSize.zero
    guard AXValueGetType(axPosition) == .cgPoint,
          AXValueGetType(axSize) == .cgSize,
          AXValueGetValue(axPosition, .cgPoint, &point),
          AXValueGetValue(axSize, .cgSize, &size)
    else {
        return nil
    }
    return CGRect(origin: point, size: size)
}

func rowContainsChatTitle(_ row: AXUIElement, target: String) -> Bool {
    var queue = children(row)
    var seen: Set<CFHashCode> = []
    while let current = queue.popLast() {
        let hash = CFHash(current)
        if seen.contains(hash) {
            continue
        }
        seen.insert(hash)

        let role = strAttr(current, kAXRoleAttribute as String) ?? ""
        let value = strAttr(current, kAXValueAttribute as String) ?? ""
        if role == kAXStaticTextRole as String, value == target {
            return true
        }
        queue.append(contentsOf: children(current))
    }
    return false
}

func findLargestTable(in window: AXUIElement) -> AXUIElement? {
    var tables: [AXUIElement] = []
    for child in children(window) {
        let role = strAttr(child, kAXRoleAttribute as String) ?? ""
        if role == kAXTableRole as String {
            tables.append(child)
            continue
        }
        if role == kAXScrollAreaRole as String {
            tables.append(contentsOf: children(child).filter {
                (strAttr($0, kAXRoleAttribute as String) ?? "") == kAXTableRole as String
            })
        }
    }
    return tables.max(by: { (frame(of: $0)?.height ?? 0) < (frame(of: $1)?.height ?? 0) })
}

let target = CommandLine.arguments.dropFirst().first ?? "박찬영"

let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.kakao.KakaoTalkMac")
guard let app = apps.first else {
    fputs("KakaoTalk not running\n", stderr)
    exit(1)
}

let appElement = AXUIElementCreateApplication(app.processIdentifier)
guard let windows = attr(appElement, kAXWindowsAttribute as String) as? [AXUIElement] else {
    fputs("No KakaoTalk windows found\n", stderr)
    exit(1)
}

guard let mainWindow = windows.first(where: { strAttr($0, kAXTitleAttribute as String) == "카카오톡" }) else {
    fputs("Chat list window not found\n", stderr)
    exit(1)
}

guard let table = findLargestTable(in: mainWindow) else {
    fputs("Chat list table not found\n", stderr)
    exit(1)
}

guard let rows = attr(table, kAXRowsAttribute as String) as? [AXUIElement] else {
    fputs("Chat list rows not found\n", stderr)
    exit(1)
}

let windowRect = frame(of: mainWindow) ?? .zero
let matches = rows.filter { rowContainsChatTitle($0, target: target) }
var visibleCount = 0

for (index, row) in matches.enumerated() {
    let rowRect = frame(of: row) ?? .zero
    let visible = rowRect.maxY >= windowRect.minY && rowRect.minY <= windowRect.maxY && rowRect.height > 0
    if visible {
        visibleCount += 1
    }
    print(
        "match[\(index)] x=\(Int(rowRect.origin.x)) y=\(Int(rowRect.origin.y)) width=\(Int(rowRect.size.width)) height=\(Int(rowRect.size.height)) visible=\(visible ? 1 : 0)"
    )
}

print("count=\(matches.count)")
print("visible_count=\(visibleCount)")
