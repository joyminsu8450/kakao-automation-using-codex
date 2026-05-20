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

func click(at point: CGPoint) {
    let source = CGEventSource(stateID: .combinedSessionState)
    let moved = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)
    moved?.post(tap: .cghidEventTap)
    usleep(100_000)
    let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left)
    let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)
    down?.post(tap: .cghidEventTap)
    usleep(60_000)
    up?.post(tap: .cghidEventTap)
}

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

guard let window = windows.first(where: { strAttr($0, kAXTitleAttribute as String) == "카카오톡" }) else {
    fputs("Chat list window not found\n", stderr)
    exit(1)
}

app.activate()
_ = AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
_ = AXUIElementSetAttributeValue(window, kAXFocusedAttribute as CFString, kCFBooleanTrue)
_ = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
Thread.sleep(forTimeInterval: 0.3)

let fields = descendants(of: window).filter {
    (strAttr($0, kAXRoleAttribute as String) ?? "") == kAXTextFieldRole as String
}

guard let field = fields.first else {
    fputs("Search field not found\n", stderr)
    exit(1)
}

if let rect = frame(of: field) {
    click(at: CGPoint(x: rect.midX, y: rect.midY))
}

_ = AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue)
print("focused_search_field")
