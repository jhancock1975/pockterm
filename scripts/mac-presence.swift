// mac-presence: prints "<locked 0|1> <seconds since real keyboard/mouse input>".
// The hardware event state leaves out the clicks and keys a UI test makes.
import CoreGraphics
let session = CGSessionCopyCurrentDictionary() as? [String: Any]
let locked = (session?["CGSSessionScreenIsLocked"] as? Bool) ?? (session == nil)
let types: [CGEventType] = [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown, .mouseMoved, .leftMouseDragged, .scrollWheel]
let idle = types.map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? 0
print(locked ? 1 : 0, Int(idle))
