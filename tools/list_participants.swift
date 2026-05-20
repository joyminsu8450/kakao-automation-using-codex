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

func findParticipantButton(in topLevelChildren: [AXUIElement]) -> AXUIElement? {
    topLevelChildren.first(where: {
        (strAttr($0, kAXRoleAttribute as String) ?? "") == kAXButtonRole as String &&
        (strAttr($0, kAXTitleAttribute as String) ?? "").contains("대화상대")
    })
}

func collectParticipantNames(in element: AXUIElement, names: inout [String], seen: inout Set<CFHashCode>) {
    let hash = CFHash(element)
    if seen.contains(hash) {
        return
    }
    seen.insert(hash)

    let role = strAttr(element, kAXRoleAttribute as String) ?? ""
    let value = strAttr(element, kAXValueAttribute as String) ?? ""
    if role == kAXStaticTextRole as String, !value.isEmpty {
        names.append(value)
    }
    for child in children(element) {
        collectParticipantNames(in: child, names: &names, seen: &seen)
    }
}

func isLikelyParticipantName(_ raw: String) -> Bool {
    let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty else {
        return false
    }

    return true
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
guard let participantButton = findParticipantButton(in: topLevelChildren) else {
    fputs("Participant button not found\n", stderr)
    exit(1)
}

var names: [String] = []
var seen: Set<CFHashCode> = []
collectParticipantNames(in: participantButton, names: &names, seen: &seen)
if names.isEmpty {
    _ = AXUIElementPerformAction(participantButton, kAXPressAction as CFString)
    Thread.sleep(forTimeInterval: 0.8)
    seen.removeAll()
    collectParticipantNames(in: participantButton, names: &names, seen: &seen)
}

var filtered: [String] = []
var seenNames = Set<String>()
for name in names where !name.isEmpty && name != chatTitle && !name.hasPrefix("대화상대 ") {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard isLikelyParticipantName(trimmed) else {
        continue
    }
    if seenNames.insert(trimmed).inserted {
        filtered.append(trimmed)
    }
}

for name in filtered {
    print(name)
}
