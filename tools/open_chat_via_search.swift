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

func descendants(of element: AXUIElement) -> [AXUIElement] {
    var result: [AXUIElement] = []
    for child in children(element) {
        result.append(child)
        result.append(contentsOf: descendants(of: child))
    }
    return result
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

func click(at point: CGPoint, count: Int = 1) {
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

func keyPress(_ keyCode: CGKeyCode, flags: CGEventFlags = []) {
    let source = CGEventSource(stateID: .combinedSessionState)
    let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true)
    let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
    down?.flags = flags
    up?.flags = flags
    down?.post(tap: .cghidEventTap)
    usleep(60_000)
    up?.post(tap: .cghidEventTap)
}

func press(_ element: AXUIElement) {
    if AXUIElementPerformAction(element, kAXPressAction as CFString) == .success {
        return
    }
    if let rect = frame(of: element) {
        click(at: CGPoint(x: rect.midX, y: rect.midY))
    }
}

func findButton(identifier: String, in element: AXUIElement) -> AXUIElement? {
    descendants(of: element).first(where: {
        (strAttr($0, kAXRoleAttribute as String) ?? "") == kAXButtonRole as String &&
        (strAttr($0, kAXIdentifierAttribute as String) ?? "") == identifier
    })
}

func findButton(description: String, in element: AXUIElement) -> AXUIElement? {
    descendants(of: element).first(where: {
        (strAttr($0, kAXRoleAttribute as String) ?? "") == kAXButtonRole as String &&
        (strAttr($0, kAXDescriptionAttribute as String) ?? "") == description
    })
}

func findTextFields(in element: AXUIElement) -> [AXUIElement] {
    descendants(of: element).filter {
        (strAttr($0, kAXRoleAttribute as String) ?? "") == kAXTextFieldRole as String
    }
}

func rowContainsTarget(_ row: AXUIElement, target: String, exactOnly: Bool) -> Bool {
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
        if role == kAXStaticTextRole as String {
            if value == target {
                return true
            }
            if !exactOnly, value.contains(target) {
                return true
            }
        }
        queue.append(contentsOf: children(current))
    }
    return false
}

func findChatListRowElement(named target: String, in window: AXUIElement) -> AXUIElement? {
    let rowContainers = descendants(of: window).filter {
        let role = strAttr($0, kAXRoleAttribute as String) ?? ""
        return role == kAXTableRole as String || role == "AXOutline"
    }

    for container in rowContainers {
        guard let rows = attr(container, kAXRowsAttribute as String) as? [AXUIElement] else {
            continue
        }
        for exactOnly in [true, false] {
            for row in rows where rowContainsTarget(row, target: target, exactOnly: exactOnly) {
                if let cell = children(row).first(where: {
                    (strAttr($0, kAXRoleAttribute as String) ?? "") == kAXCellRole as String
                }) {
                    return cell
                }
                return row
            }
        }
    }
    return nil
}

let target = CommandLine.arguments.dropFirst().first ?? "기명제"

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

guard let friendsButton = findButton(identifier: "friends", in: chatListWindow) else {
    fputs("Friends tab button not found\n", stderr)
    exit(1)
}

press(friendsButton)
Thread.sleep(forTimeInterval: 0.5)

var fields = findTextFields(in: chatListWindow)
if fields.isEmpty {
    guard let searchButton = findButton(description: "검색", in: chatListWindow) else {
        fputs("Search button not found\n", stderr)
        exit(1)
    }

    press(searchButton)
    Thread.sleep(forTimeInterval: 0.5)
    fields = findTextFields(in: chatListWindow)
}

guard let searchField = fields.first else {
    fputs("Search field not found\n", stderr)
    exit(1)
}

if let rect = frame(of: searchField) {
    click(at: CGPoint(x: rect.midX, y: rect.midY))
}

_ = AXUIElementSetAttributeValue(searchField, kAXFocusedAttribute as CFString, kCFBooleanTrue)
Thread.sleep(forTimeInterval: 0.2)

AXUIElementSetAttributeValue(searchField, kAXValueAttribute as CFString, "" as CFTypeRef)
Thread.sleep(forTimeInterval: 0.1)
AXUIElementSetAttributeValue(searchField, kAXValueAttribute as CFString, target as CFTypeRef)
Thread.sleep(forTimeInterval: 0.8)

guard let rowElement = findChatListRowElement(named: target, in: chatListWindow) else {
    fputs("Search result not found: \(target)\n", stderr)
    exit(1)
}

guard let targetFrame = frame(of: rowElement) else {
    fputs("Could not resolve frame for search result: \(target)\n", stderr)
    exit(1)
}

let clickPoint = CGPoint(x: targetFrame.midX, y: targetFrame.midY)
print("OPEN_FRIEND_DM \(target) @ \(Int(clickPoint.x)),\(Int(clickPoint.y))")
click(at: clickPoint, count: 2)
Thread.sleep(forTimeInterval: 0.25)
keyPress(36)
Thread.sleep(forTimeInterval: 1.0)

if let refreshedWindows = attr(appElement, kAXWindowsAttribute as String) as? [AXUIElement] {
    for candidate in refreshedWindows {
        print("window=\(strAttr(candidate, kAXTitleAttribute as String) ?? "")")
    }
}
