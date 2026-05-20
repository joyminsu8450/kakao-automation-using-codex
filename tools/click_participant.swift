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

func findParticipantButton(in topLevelChildren: [AXUIElement]) -> AXUIElement? {
    topLevelChildren.first(where: {
        (strAttr($0, kAXRoleAttribute as String) ?? "") == kAXButtonRole as String &&
        (strAttr($0, kAXTitleAttribute as String) ?? "").contains("대화상대")
    })
}

func findStaticText(named target: String, in element: AXUIElement) -> AXUIElement? {
    let role = strAttr(element, kAXRoleAttribute as String) ?? ""
    let value = strAttr(element, kAXValueAttribute as String) ?? ""
    if role == kAXStaticTextRole as String, value == target {
        return element
    }
    for child in children(element) {
        if let found = findStaticText(named: target, in: child) {
            return found
        }
    }
    return nil
}

func findPressablePopoverButton(in element: AXUIElement) -> AXUIElement? {
    let role = strAttr(element, kAXRoleAttribute as String) ?? ""
    if role == kAXButtonRole as String {
        var actionNames: CFArray?
        if AXUIElementCopyActionNames(element, &actionNames) == .success,
           let actions = actionNames as? [String],
           actions.contains(kAXPressAction as String)
        {
            return element
        }
    }
    for child in children(element) {
        if let found = findPressablePopoverButton(in: child) {
            return found
        }
    }
    return nil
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

let chatTitle = CommandLine.arguments.dropFirst().first ?? "개발자_스터디_모임"
let participantName = CommandLine.arguments.dropFirst(2).first ?? "김민수"
let clickMode = CommandLine.arguments.dropFirst(3).first ?? "text"
let clickCount = Int(CommandLine.arguments.dropFirst(4).first ?? "1") ?? 1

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

guard let window = windows.first(where: { strAttr($0, kAXTitleAttribute as String) == chatTitle }) else {
    fputs("Window not found: \(chatTitle)\n", stderr)
    exit(1)
}

let topLevelChildren = children(window)
guard let participantButton = findParticipantButton(in: topLevelChildren) else {
    fputs("Participant button not found\n", stderr)
    exit(1)
}

var targetElement = findStaticText(named: participantName, in: participantButton)
if targetElement == nil {
    _ = AXUIElementPerformAction(participantButton, kAXPressAction as CFString)
    Thread.sleep(forTimeInterval: 0.8)
    targetElement = findStaticText(named: participantName, in: participantButton)
}
if targetElement == nil {
    _ = AXUIElementPerformAction(participantButton, kAXPressAction as CFString)
    Thread.sleep(forTimeInterval: 0.8)
    targetElement = findStaticText(named: participantName, in: participantButton)
}

guard let targetElement else {
    fputs("Participant not found in popover: \(participantName)\n", stderr)
    exit(1)
}

let clickableElement: AXUIElement
if clickMode == "button",
   let cell = parent(targetElement),
   let avatarButton = children(cell).first(where: {
       (strAttr($0, kAXRoleAttribute as String) ?? "") == kAXButtonRole as String
   })
{
    clickableElement = avatarButton
} else if clickMode == "cell",
          let cell = parent(targetElement)
{
    clickableElement = cell
} else {
    clickableElement = targetElement
}

guard let targetFrame = frame(of: clickableElement) else {
    fputs("Could not resolve frame for participant: \(participantName)\n", stderr)
    exit(1)
}

let clickPoint = CGPoint(x: targetFrame.midX, y: targetFrame.midY)
print("CLICK \(participantName) mode=\(clickMode) count=\(clickCount) @ \(Int(clickPoint.x)),\(Int(clickPoint.y))")
click(at: clickPoint, count: clickCount)
if clickMode == "action" {
    Thread.sleep(forTimeInterval: 0.5)
    if let actionButton = findPressablePopoverButton(in: participantButton),
       let actionFrame = frame(of: actionButton)
    {
        let actionPoint = CGPoint(x: actionFrame.midX, y: actionFrame.midY)
        print("CLICK action @ \(Int(actionPoint.x)),\(Int(actionPoint.y))")
        click(at: actionPoint)
    }
}
Thread.sleep(forTimeInterval: 1.0)

if let refreshedWindows = attr(appElement, kAXWindowsAttribute as String) as? [AXUIElement] {
    for candidate in refreshedWindows {
        print("window=\(strAttr(candidate, kAXTitleAttribute as String) ?? "")")
    }
}
