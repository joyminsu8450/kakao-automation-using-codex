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

func printTree(_ element: AXUIElement, depth: Int, maxDepth: Int, seen: inout Set<CFHashCode>) {
    let hash = CFHash(element)
    let indent = String(repeating: "  ", count: depth)
    if seen.contains(hash) {
        print("\(indent)<cycle>")
        return
    }
    seen.insert(hash)

    let role = strAttr(element, kAXRoleAttribute as String) ?? "?"
    let title = strAttr(element, kAXTitleAttribute as String) ?? ""
    let value = strAttr(element, kAXValueAttribute as String) ?? ""
    var actionText = ""
    var actionNames: CFArray?
    if AXUIElementCopyActionNames(element, &actionNames) == .success,
       let actions = actionNames as? [String],
       !actions.isEmpty
    {
        actionText = " actions=\(actions.joined(separator: ","))"
    }
    print("\(indent)role=\(role) title=\(title) value=\(value)\(actionText)")
    guard depth < maxDepth else { return }
    for child in children(element) {
        printTree(child, depth: depth + 1, maxDepth: maxDepth, seen: &seen)
    }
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

guard let window = windows.first(where: { strAttr($0, kAXTitleAttribute as String) == chatTitle }) else {
    fputs("Window not found: \(chatTitle)\n", stderr)
    exit(1)
}

let topLevelChildren = children(window)
guard let button = topLevelChildren.first(where: {
    (strAttr($0, kAXRoleAttribute as String) ?? "") == kAXButtonRole as String &&
    (strAttr($0, kAXTitleAttribute as String) ?? "").contains("대화상대")
}) else {
    fputs("Participant button not found\n", stderr)
    exit(1)
}

let pressResult = AXUIElementPerformAction(button, kAXPressAction as CFString)
print("PRESS_RESULT=\(pressResult.rawValue)")
Thread.sleep(forTimeInterval: 0.8)

var attributeNamesRef: CFArray?
if AXUIElementCopyAttributeNames(button, &attributeNamesRef) == .success,
   let attributeNames = attributeNamesRef as? [String]
{
    print("ATTRIBUTES=\(attributeNames.joined(separator: ","))")
}

print("TOP_LEVEL")
for child in children(window) {
    let role = strAttr(child, kAXRoleAttribute as String) ?? "?"
    let title = strAttr(child, kAXTitleAttribute as String) ?? ""
    let value = strAttr(child, kAXValueAttribute as String) ?? ""
    print("child role=\(role) title=\(title) value=\(value)")
}

print("BUTTON_TREE")
var seen: Set<CFHashCode> = []
printTree(button, depth: 0, maxDepth: 8, seen: &seen)
