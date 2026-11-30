import AppKit

/// The private Touch Bar plumbing, all in one place.
///
/// Honesty corner: the NSTouchBar API itself is official AppKit, but Apple
/// never shipped a public way for a *background* app to put content on the
/// Touch Bar. Every Touch Bar customizer (Pock, MTMR, …) uses these same
/// AppKit class methods and DFRFoundation functions, stable since macOS
/// 10.14. We look them up at runtime and quietly do nothing if a future
/// macOS removes them: ClaudeBar degrades, it never crashes.
///
///  - system tray item: a permanent button next to the Control Strip,
///    shown over every app (that's where the Claude pet lives)
///  - system-modal bar: a full Touch Bar we present on top of everything
enum SystemModalTouchBar {
    private static let dfr = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_NOW)

    /// Implementation of a class method, if this macOS still has it.
    private static func classMethod(_ cls: AnyClass, _ name: String) -> (Selector, IMP)? {
        let sel = NSSelectorFromString(name)
        guard let meta = object_getClass(cls), class_respondsToSelector(meta, sel),
              let imp = class_getMethodImplementation(meta, sel) else { return nil }
        return (sel, imp)
    }

    private static func dfrFunction<T>(_ name: String, as _: T.Type) -> T? {
        guard let dfr = dfr, let sym = dlsym(dfr, name) else { return nil }
        return unsafeBitCast(sym, to: T.self)
    }

    /// Covers the whole Touch Bar, Control Strip included, until dismissed.
    /// `trayIdentifier` ties the bar to our tray item.
    static func present(_ bar: NSTouchBar, trayIdentifier: NSTouchBarItem.Identifier) {
        typealias Present = @convention(c) (AnyClass, Selector, NSTouchBar, Int64, NSString) -> Void
        guard let (sel, imp) = classMethod(NSTouchBar.self, "presentSystemModalTouchBar:placement:systemTrayItemIdentifier:") else { return }
        // placement 1 = full width, over the Control Strip too.
        unsafeBitCast(imp, to: Present.self)(NSTouchBar.self, sel, bar, 1, trayIdentifier.rawValue as NSString)
    }

    static func dismiss(_ bar: NSTouchBar) {
        typealias Dismiss = @convention(c) (AnyClass, Selector, NSTouchBar) -> Void
        guard let (sel, imp) = classMethod(NSTouchBar.self, "dismissSystemModalTouchBar:") else { return }
        unsafeBitCast(imp, to: Dismiss.self)(NSTouchBar.self, sel, bar)
    }

    /// Pins `item` next to the Control Strip, over every app, for good.
    static func addTrayItem(_ item: NSTouchBarItem) {
        typealias Add = @convention(c) (AnyClass, Selector, NSTouchBarItem) -> Void
        typealias ShowCloseBox = @convention(c) (ObjCBool) -> Void

        if let (sel, imp) = classMethod(NSTouchBarItem.self, "addSystemTrayItem:") {
            unsafeBitCast(imp, to: Add.self)(NSTouchBarItem.self, sel, item)
        }
        showTrayItem(item.identifier)
        // Our bar has its own collapse button (the pet), so hide the system ✕.
        dfrFunction("DFRSystemModalShowsCloseBoxWhenFrontMost", as: ShowCloseBox.self)?(false)
    }

    /// Dismissing a system-modal bar also hides its tray item, so this is
    /// called again after every dismiss.
    static func showTrayItem(_ identifier: NSTouchBarItem.Identifier) {
        typealias SetPresence = @convention(c) (NSString, ObjCBool) -> Void
        dfrFunction("DFRElementSetControlStripPresenceForIdentifier", as: SetPresence.self)?(
            identifier.rawValue as NSString, true)
    }
}
