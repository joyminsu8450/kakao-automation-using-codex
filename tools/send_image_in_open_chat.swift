import Foundation
import AppKit
import ApplicationServices

enum SendImageError: Error, CustomStringConvertible {
    case kakaoNotRunning
    case windowNotFound(String)
    case composerNotFound
    case sendButtonNotFound
    case imageLoadFailed(String)
    case pasteDidNotChangeComposer
    case sendDidNotReflect(Int, Int)

    var description: String {
        switch self {
        case .kakaoNotRunning:
            return "KakaoTalk not running"
        case .windowNotFound(let title):
            return "Window not found: \(title)"
        case .composerNotFound:
            return "Composer text area not found"
        case .sendButtonNotFound:
            return "Send button not found"
        case .imageLoadFailed(let path):
            return "Could not load image: \(path)"
        case .pasteDidNotChangeComposer:
            return "Image paste did not change composer state"
        case .sendDidNotReflect(let before, let after):
            return "Send did not reflect in message table (rows before=\(before), after=\(after))"
        }
    }
}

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

func boolAttr(_ element: AXUIElement, _ name: String) -> Bool? {
    if let value = attr(element, name) as? Bool {
        return value
    }
    if let value = attr(element, name) as? NSNumber {
        return value.boolValue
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

func topLevelChildren(_ window: AXUIElement) -> [AXUIElement] {
    return children(window)
}

func matchesWindowTitle(_ candidate: String, target: String) -> Bool {
    if candidate == target {
        return true
    }

    return candidate.hasPrefix(target + ",")
}

func findWindow(appElement: AXUIElement, title: String) -> AXUIElement? {
    guard let windows = attr(appElement, kAXWindowsAttribute as String) as? [AXUIElement] else {
        return nil
    }
    return windows.first(where: {
        matchesWindowTitle(strAttr($0, kAXTitleAttribute as String) ?? "", target: title)
    })
}

func findComposerTextArea(in window: AXUIElement) -> AXUIElement? {
    let candidates = topLevelChildren(window).filter {
        (strAttr($0, kAXRoleAttribute as String) ?? "") == kAXScrollAreaRole as String
    }

    let sorted = candidates.sorted {
        (frame(of: $0)?.maxY ?? 0) > (frame(of: $1)?.maxY ?? 0)
    }

    for candidate in sorted {
        if let textArea = descendants(of: candidate).first(where: {
            (strAttr($0, kAXRoleAttribute as String) ?? "") == kAXTextAreaRole as String
        }) {
            return textArea
        }
    }
    return nil
}

func findMessageTable(in window: AXUIElement) -> AXUIElement? {
    let candidates = descendants(of: window).filter {
        (strAttr($0, kAXRoleAttribute as String) ?? "") == kAXTableRole as String
    }
    return candidates.max(by: { (frame(of: $0)?.height ?? 0) < (frame(of: $1)?.height ?? 0) })
}

func rowCount(of table: AXUIElement?) -> Int {
    guard let table, let rows = attr(table, kAXRowsAttribute as String) as? [AXUIElement] else {
        return 0
    }
    return rows.count
}

func findSendButton(in window: AXUIElement) -> AXUIElement? {
    let buttons = topLevelChildren(window).filter {
        (strAttr($0, kAXRoleAttribute as String) ?? "") == kAXButtonRole as String
    }

    let likelyButtons = buttons.filter {
        guard let rect = frame(of: $0) else { return false }
        return rect.width >= 60 && rect.height >= 28
    }

    return likelyButtons.max(by: { (frame(of: $0)?.maxY ?? 0) < (frame(of: $1)?.maxY ?? 0) })
}

func findSheet(in window: AXUIElement) -> AXUIElement? {
    return descendants(of: window).first(where: {
        (strAttr($0, kAXRoleAttribute as String) ?? "") == kAXSheetRole as String
    })
}

func findDefaultButton(in sheet: AXUIElement) -> AXUIElement? {
    let buttons = descendants(of: sheet).filter {
        (strAttr($0, kAXRoleAttribute as String) ?? "") == kAXButtonRole as String
    }
    let enabled = buttons.filter { boolAttr($0, kAXEnabledAttribute as String) ?? false }
    return enabled.max(by: { (frame(of: $0)?.maxX ?? 0) < (frame(of: $1)?.maxX ?? 0) })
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

func keyPress(keyCode: CGKeyCode, flags: CGEventFlags = []) {
    let source = CGEventSource(stateID: .combinedSessionState)
    let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true)
    let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
    down?.flags = flags
    up?.flags = flags
    down?.post(tap: .cghidEventTap)
    usleep(60_000)
    up?.post(tap: .cghidEventTap)
}

func focusWindow(_ window: AXUIElement, app: NSRunningApplication) {
    app.activate()
    _ = AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
    _ = AXUIElementSetAttributeValue(window, kAXFocusedAttribute as CFString, kCFBooleanTrue)
    _ = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
    Thread.sleep(forTimeInterval: 0.3)
}

func loadImageToPasteboard(_ path: String) throws {
    let url = URL(fileURLWithPath: path)
    guard let image = NSImage(contentsOf: url) else {
        throw SendImageError.imageLoadFailed(path)
    }

    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()

    if pasteboard.writeObjects([image]) {
        return
    }

    guard let data = try? Data(contentsOf: url) else {
        throw SendImageError.imageLoadFailed(path)
    }

    if pasteboard.setData(data, forType: .png) {
        return
    }

    throw SendImageError.imageLoadFailed(path)
}

func enableComposer(_ textArea: AXUIElement) {
    if let rect = frame(of: textArea) {
        click(at: CGPoint(x: rect.midX, y: rect.midY))
    }
    _ = AXUIElementSetAttributeValue(textArea, kAXFocusedAttribute as CFString, kCFBooleanTrue)
    Thread.sleep(forTimeInterval: 0.2)
}

func waitForSendButtonChange(_ sendButton: AXUIElement, timeout: TimeInterval) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if boolAttr(sendButton, kAXEnabledAttribute as String) ?? false {
            return true
        }
        if let rect = frame(of: sendButton), rect.width > 0 {
            // Still give the UI time to turn the pasted image into a sendable state.
        }
        Thread.sleep(forTimeInterval: 0.15)
    }
    return false
}

func pressElement(_ element: AXUIElement) {
    if AXUIElementPerformAction(element, kAXPressAction as CFString) == .success {
        return
    }
    if let rect = frame(of: element) {
        click(at: CGPoint(x: rect.midX, y: rect.midY))
    }
}

func waitForRowIncrease(window: AXUIElement, baseline: Int, timeout: TimeInterval) -> Int {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        let count = rowCount(of: findMessageTable(in: window))
        if count > baseline {
            return count
        }
        Thread.sleep(forTimeInterval: 0.2)
    }
    return rowCount(of: findMessageTable(in: window))
}

func closeWindow(_ window: AXUIElement) {
    guard let closeButtonValue = attr(window, kAXCloseButtonAttribute as String) else {
        keyPress(keyCode: 13, flags: .maskCommand) // Cmd+W
        return
    }
    let closeButton = closeButtonValue as! AXUIElement
    pressElement(closeButton)
    Thread.sleep(forTimeInterval: 0.2)
    keyPress(keyCode: 13, flags: .maskCommand) // Cmd+W fallback when AX close is ignored.
}

let chatTitle = CommandLine.arguments.dropFirst().first ?? "이승준형"
let imagePath = CommandLine.arguments.dropFirst(2).first ?? ""
let closeAfterSend = CommandLine.arguments.contains("--close-after-send")

do {
    let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.kakao.KakaoTalkMac")
    guard let app = apps.first else {
        throw SendImageError.kakaoNotRunning
    }

    let appElement = AXUIElementCreateApplication(app.processIdentifier)
    guard let window = findWindow(appElement: appElement, title: chatTitle) else {
        throw SendImageError.windowNotFound(chatTitle)
    }

    focusWindow(window, app: app)

    guard let composer = findComposerTextArea(in: window) else {
        throw SendImageError.composerNotFound
    }
    guard let sendButton = findSendButton(in: window) else {
        throw SendImageError.sendButtonNotFound
    }

    let baselineRows = rowCount(of: findMessageTable(in: window))
    print("baseline_rows=\(baselineRows)")

    try loadImageToPasteboard(imagePath)
    enableComposer(composer)

    var pasted = false
    for attempt in 1...2 {
        keyPress(keyCode: 9, flags: .maskCommand) // Cmd+V
        print("paste_attempt=\(attempt)")
        Thread.sleep(forTimeInterval: 0.6)

        if let sheet = findSheet(in: window), let defaultButton = findDefaultButton(in: sheet) {
            print("sheet_detected=yes")
            pressElement(defaultButton)
            pasted = true
            break
        }

        if waitForSendButtonChange(sendButton, timeout: 1.0) {
            print("send_button_enabled=yes")
            pasted = true
            break
        }
    }

    guard pasted else {
        throw SendImageError.pasteDidNotChangeComposer
    }

    if boolAttr(sendButton, kAXEnabledAttribute as String) ?? false {
        pressElement(sendButton)
        print("send_pressed=yes")
    } else {
        keyPress(keyCode: 36) // Return
        print("send_pressed=return")
    }

    let afterRows = waitForRowIncrease(window: window, baseline: baselineRows, timeout: 4.0)
    print("after_rows=\(afterRows)")
    guard afterRows > baselineRows else {
        throw SendImageError.sendDidNotReflect(baselineRows, afterRows)
    }

    print("SUCCESS \(chatTitle)")
    if closeAfterSend {
        closeWindow(window)
    }
} catch {
    fputs("\(error)\n", stderr)
    exit(1)
}
