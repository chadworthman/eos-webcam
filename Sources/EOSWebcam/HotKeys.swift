import Carbon.HIToolbox

/// Control-Option-Command shortcuts that work while another app is in front. Needs no special permission.
@MainActor enum HotKeys {
    private static var actions = [UInt32: () -> Void]()

    static func add(_ key: Int, _ action: @escaping () -> Void) {
        if actions.isEmpty {
            var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var id = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                  MemoryLayout<EventHotKeyID>.size, nil, &id)
                MainActor.assumeIsolated { HotKeys.actions[id.id]?() }
                return noErr
            }, 1, &kind, nil, nil)
        }
        actions[UInt32(key)] = action
        var ref: EventHotKeyRef?
        RegisterEventHotKey(UInt32(key), UInt32(controlKey | optionKey | cmdKey), EventHotKeyID(signature: 0x454F5357, id: UInt32(key)),
                            GetApplicationEventTarget(), 0, &ref)
    }
}
