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

func parent(_ element: AXUIElement) -> AXUIElement? {
    guard let value = attr(element, kAXParentAttribute as String) else {
        return nil
    }
    return (value as! AXUIElement)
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

func click(at point: CGPoint, count: Int = 2) {
    let source = CGEventSource(stateID: .combinedSessionState)
    let moved = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)
    moved?.post(tap: .cghidEventTap)
    usleep(100_000)
    for index in 0..<max(1, count) {
        let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left)
        let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)
        down?.setIntegerValueField(.mouseEventClickState, value: Int64(index + 1))
        up?.setIntegerValueField(.mouseEventClickState, value: Int64(index + 1))
        down?.post(tap: .cghidEventTap)
        usleep(60_000)
        up?.post(tap: .cghidEventTap)
        if index < max(1, count) - 1 {
            usleep(120_000)
        }
    }
}

func keyPress(_ keyCode: CGKeyCode) {
    let source = CGEventSource(stateID: .combinedSessionState)
    let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true)
    let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
    down?.post(tap: .cghidEventTap)
    usleep(60_000)
    up?.post(tap: .cghidEventTap)
}

func findLargestTable(in element: AXUIElement) -> AXUIElement? {
    var tables: [AXUIElement] = []
    for child in children(element) {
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

func findChatListRowElement(named target: String, in window: AXUIElement) -> AXUIElement? {
    guard let table = findLargestTable(in: window) else {
        return nil
    }
    guard let rows = attr(table, kAXRowsAttribute as String) as? [AXUIElement] else {
        return nil
    }
    for row in rows where rowContainsChatTitle(row, target: target) {
        if let cell = children(row).first(where: {
            (strAttr($0, kAXRoleAttribute as String) ?? "") == kAXCellRole as String
        }) {
            return cell
        }
        return row
    }
    return nil
}

let chatTitle = CommandLine.arguments.dropFirst().first ?? "개발자_스터디_모임"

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

guard let chatListWindow = windows.first(where: { strAttr($0, kAXTitleAttribute as String) == "카카오톡" }) else {
    fputs("Chat list window not found\n", stderr)
    exit(1)
}

app.activate()
_ = AXUIElementSetAttributeValue(chatListWindow, kAXMainAttribute as CFString, kCFBooleanTrue)
_ = AXUIElementSetAttributeValue(chatListWindow, kAXFocusedAttribute as CFString, kCFBooleanTrue)
_ = AXUIElementPerformAction(chatListWindow, kAXRaiseAction as CFString)
Thread.sleep(forTimeInterval: 0.3)

guard let rowElement = findChatListRowElement(named: chatTitle, in: chatListWindow) else {
    fputs("Chat row not found in chat list: \(chatTitle)\n", stderr)
    exit(1)
}

guard let targetFrame = frame(of: rowElement) else {
    fputs("Could not resolve frame for chat row: \(chatTitle)\n", stderr)
    exit(1)
}

let clickPoint = CGPoint(x: targetFrame.midX, y: targetFrame.midY)
print("OPEN_CHAT \(chatTitle) @ \(Int(clickPoint.x)),\(Int(clickPoint.y))")
click(at: clickPoint)
Thread.sleep(forTimeInterval: 0.25)
keyPress(36)
Thread.sleep(forTimeInterval: 1.0)

if let refreshedWindows = attr(appElement, kAXWindowsAttribute as String) as? [AXUIElement] {
    for candidate in refreshedWindows {
        print("window=\(strAttr(candidate, kAXTitleAttribute as String) ?? "")")
    }
}
