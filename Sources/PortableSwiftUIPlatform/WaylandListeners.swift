#if os(Linux)
  import CWayland
  import CWaylandProtocols

  /// Static Wayland listener tables isolated to `@MainActor`.
  ///
  /// Wayland stores pointers to these structs for the lifetime of each proxy, so they reside in static storage.
  @MainActor
  enum WaylandListeners {
    static var registry = unsafe wl_registry_listener(
      global: { data, registry, name, interface, version in
        guard let data = unsafe data, let registry = unsafe registry,
          let interface = unsafe interface
        else { return }
        let interfaceName = unsafe String(cString: interface)
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        nonisolated(unsafe) let regPtr: OpaquePointer = unsafe registry
        MainActor.assumeIsolated {
          let app = unsafe Unmanaged<Application>.fromOpaque(dataPtr).takeUnretainedValue()
          unsafe app.onRegistryGlobal(
            registry: regPtr, name: name, interface: interfaceName, version: version)
        }
      },
      global_remove: { data, _, name in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let app = unsafe Unmanaged<Application>.fromOpaque(dataPtr).takeUnretainedValue()
          app.onRegistryGlobalRemove(name: name)
        }
      }
    )

    static var xdgWmBase = unsafe xdg_wm_base_listener(
      ping: { _, wmBase, serial in
        if let wmBase = unsafe wmBase {
          unsafe xdg_wm_base_pong(wmBase, serial)
        }
      }
    )

    static var seat = unsafe wl_seat_listener(
      capabilities: { data, seat, capabilities in
        guard let data = unsafe data, let seat = unsafe seat else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        nonisolated(unsafe) let seatPtr: OpaquePointer = unsafe seat
        MainActor.assumeIsolated {
          let app = unsafe Unmanaged<Application>.fromOpaque(dataPtr).takeUnretainedValue()
          unsafe app.onSeatCapabilities(seat: seatPtr, capabilities: capabilities)
        }
      },
      name: { _, _, _ in }
    )

    static var pointer = unsafe wl_pointer_listener(
      enter: { data, _, serial, surface, surfaceX, surfaceY in
        guard let data = unsafe data, let surface = unsafe surface else { return }
        let x = wl_fixed_to_double(surfaceX)
        let y = wl_fixed_to_double(surfaceY)
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        nonisolated(unsafe) let surfPtr: OpaquePointer = unsafe surface
        MainActor.assumeIsolated {
          let app = unsafe Unmanaged<Application>.fromOpaque(dataPtr).takeUnretainedValue()
          unsafe app.onPointerEnter(surface: surfPtr, serial: serial, x: x, y: y)
        }
      },
      leave: { data, _, serial, surface in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        nonisolated(unsafe) let surfPtr: OpaquePointer? = unsafe surface
        MainActor.assumeIsolated {
          let app = unsafe Unmanaged<Application>.fromOpaque(dataPtr).takeUnretainedValue()
          unsafe app.onPointerLeave(surface: surfPtr, serial: serial)
        }
      },
      motion: { data, _, time, surfaceX, surfaceY in
        guard let data = unsafe data else { return }
        let x = wl_fixed_to_double(surfaceX)
        let y = wl_fixed_to_double(surfaceY)
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let app = unsafe Unmanaged<Application>.fromOpaque(dataPtr).takeUnretainedValue()
          app.onPointerMotion(time: time, x: x, y: y)
        }
      },
      button: { data, _, serial, time, button, state in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let app = unsafe Unmanaged<Application>.fromOpaque(dataPtr).takeUnretainedValue()
          app.onPointerButton(serial: serial, time: time, button: button, state: state)
        }
      },
      axis: { data, _, time, axis, value in
        guard let data = unsafe data else { return }
        let delta = wl_fixed_to_double(value)
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let app = unsafe Unmanaged<Application>.fromOpaque(dataPtr).takeUnretainedValue()
          app.onPointerAxis(time: time, axis: axis, value: delta)
        }
      },
      frame: { data, _ in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let app = unsafe Unmanaged<Application>.fromOpaque(dataPtr).takeUnretainedValue()
          app.onPointerFrame()
        }
      },
      axis_source: { _, _, _ in },
      axis_stop: { _, _, _, _ in },
      axis_discrete: { _, _, _, _ in },
      axis_value120: { data, _, axis, value120 in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let app = unsafe Unmanaged<Application>.fromOpaque(dataPtr).takeUnretainedValue()
          app.onPointerAxisValue120(axis: axis, value120: value120)
        }
      },
      axis_relative_direction: { _, _, _, _ in }
    )

    static var keyboard = unsafe wl_keyboard_listener(
      keymap: { data, _, format, fd, size in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let app = unsafe Unmanaged<Application>.fromOpaque(dataPtr).takeUnretainedValue()
          app.onKeyboardKeymap(format: format, fd: fd, size: size)
        }
      },
      enter: { data, _, serial, surface, _ in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        nonisolated(unsafe) let surfPtr: OpaquePointer? = unsafe surface
        MainActor.assumeIsolated {
          let app = unsafe Unmanaged<Application>.fromOpaque(dataPtr).takeUnretainedValue()
          unsafe app.onKeyboardEnter(surface: surfPtr, serial: serial)
        }
      },
      leave: { data, _, serial, surface in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        nonisolated(unsafe) let surfPtr: OpaquePointer? = unsafe surface
        MainActor.assumeIsolated {
          let app = unsafe Unmanaged<Application>.fromOpaque(dataPtr).takeUnretainedValue()
          unsafe app.onKeyboardLeave(surface: surfPtr, serial: serial)
        }
      },
      key: { data, _, serial, time, key, state in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let app = unsafe Unmanaged<Application>.fromOpaque(dataPtr).takeUnretainedValue()
          app.onKeyboardKey(serial: serial, time: time, key: key, state: state)
        }
      },
      modifiers: { data, _, serial, depressed, latched, locked, group in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let app = unsafe Unmanaged<Application>.fromOpaque(dataPtr).takeUnretainedValue()
          app.onKeyboardModifiers(
            serial: serial, depressed: depressed, latched: latched, locked: locked, group: group)
        }
      },
      repeat_info: { data, _, rate, delay in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let app = unsafe Unmanaged<Application>.fromOpaque(dataPtr).takeUnretainedValue()
          app.onKeyboardRepeatInfo(rate: rate, delay: delay)
        }
      }
    )

    static var textInput = unsafe zwp_text_input_v3_listener(
      enter: { data, _, surface in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        nonisolated(unsafe) let surfPtr: OpaquePointer? = unsafe surface
        MainActor.assumeIsolated {
          let app = unsafe Unmanaged<Application>.fromOpaque(dataPtr).takeUnretainedValue()
          unsafe app.onTextInputEnter(surface: surfPtr)
        }
      },
      leave: { data, _, surface in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        nonisolated(unsafe) let surfPtr: OpaquePointer? = unsafe surface
        MainActor.assumeIsolated {
          let app = unsafe Unmanaged<Application>.fromOpaque(dataPtr).takeUnretainedValue()
          unsafe app.onTextInputLeave(surface: surfPtr)
        }
      },
      preedit_string: { data, _, text, cursorBegin, cursorEnd in
        guard let data = unsafe data else { return }
        let swiftText = unsafe text.map { unsafe String(cString: $0) }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let app = unsafe Unmanaged<Application>.fromOpaque(dataPtr).takeUnretainedValue()
          app.onTextInputPreedit(text: swiftText, cursorBegin: cursorBegin, cursorEnd: cursorEnd)
        }
      },
      commit_string: { data, _, text in
        guard let data = unsafe data else { return }
        let swiftText = unsafe text.map { unsafe String(cString: $0) }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let app = unsafe Unmanaged<Application>.fromOpaque(dataPtr).takeUnretainedValue()
          app.onTextInputCommit(text: swiftText)
        }
      },
      delete_surrounding_text: { data, _, beforeLength, afterLength in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let app = unsafe Unmanaged<Application>.fromOpaque(dataPtr).takeUnretainedValue()
          app.onTextInputDeleteSurrounding(before: beforeLength, after: afterLength)
        }
      },
      done: { data, _, serial in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let app = unsafe Unmanaged<Application>.fromOpaque(dataPtr).takeUnretainedValue()
          app.onTextInputDone(serial: serial)
        }
      }
    )

    static var xdgSurface = unsafe xdg_surface_listener(
      configure: { data, _, serial in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let window = unsafe Unmanaged<Window>.fromOpaque(dataPtr).takeUnretainedValue()
          window.onXdgSurfaceConfigure(serial: serial)
        }
      }
    )

    static var xdgToplevel = unsafe xdg_toplevel_listener(
      configure: { data, _, width, height, states in
        guard let data = unsafe data else { return }
        var parsedStates: [UInt32] = []
        if let states = unsafe states, let rawData = unsafe states.pointee.data {
          let count = unsafe states.pointee.size / MemoryLayout<UInt32>.stride
          let buffer = unsafe UnsafeBufferPointer(
            start: rawData.assumingMemoryBound(to: UInt32.self), count: count)
          parsedStates = unsafe Array(buffer)
        }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let window = unsafe Unmanaged<Window>.fromOpaque(dataPtr).takeUnretainedValue()
          window.onXdgToplevelConfigure(width: width, height: height, states: parsedStates)
        }
      },
      close: { data, _ in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let window = unsafe Unmanaged<Window>.fromOpaque(dataPtr).takeUnretainedValue()
          window.onXdgToplevelClose()
        }
      },
      configure_bounds: { _, _, _, _ in },
      wm_capabilities: { _, _, _ in }
    )

    static var decoration = unsafe zxdg_toplevel_decoration_v1_listener(
      configure: { data, _, mode in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let window = unsafe Unmanaged<Window>.fromOpaque(dataPtr).takeUnretainedValue()
          window.onDecorationConfigure(mode: mode)
        }
      }
    )

    static var fractionalScale = unsafe wp_fractional_scale_v1_listener(
      preferred_scale: { data, _, scale in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let window = unsafe Unmanaged<Window>.fromOpaque(dataPtr).takeUnretainedValue()
          window.onFractionalScale(numerator: scale)
        }
      }
    )

    static var frameCallback = unsafe wl_callback_listener(
      done: { data, callback, _ in
        if let callback = unsafe callback {
          unsafe wl_callback_destroy(callback)
        }
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let window = unsafe Unmanaged<Window>.fromOpaque(dataPtr).takeUnretainedValue()
          window.onFrameCallbackDone()
        }
      }
    )

    static var sessionLock = unsafe ext_session_lock_v1_listener(
      locked: { data, _ in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let target = unsafe Unmanaged<SessionLock>.fromOpaque(dataPtr).takeUnretainedValue()
          target.onLockedEvent()
        }
      },
      finished: { data, _ in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let target = unsafe Unmanaged<SessionLock>.fromOpaque(dataPtr).takeUnretainedValue()
          target.onFinishedEvent()
        }
      }
    )

    static var sessionLockSurface = unsafe ext_session_lock_surface_v1_listener(
      configure: { data, _, serial, width, height in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let target = unsafe Unmanaged<SessionLockSurface>.fromOpaque(dataPtr)
            .takeUnretainedValue()
          target.onConfigure(serial: serial, width: width, height: height)
        }
      }
    )

    static var sessionLockFractionalScale = unsafe wp_fractional_scale_v1_listener(
      preferred_scale: { data, _, scale in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let target = unsafe Unmanaged<SessionLockSurface>.fromOpaque(dataPtr)
            .takeUnretainedValue()
          target.onFractionalScale(numerator: scale)
        }
      }
    )

    static var sessionLockFrameCallback = unsafe wl_callback_listener(
      done: { data, callback, _ in
        if let callback = unsafe callback {
          unsafe wl_callback_destroy(callback)
        }
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let target = unsafe Unmanaged<SessionLockSurface>.fromOpaque(dataPtr)
            .takeUnretainedValue()
          target.onFrameCallbackDone()
        }
      }
    )

    static var layerSurface = unsafe zwlr_layer_surface_v1_listener(
      configure: { data, _, serial, width, height in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let target = unsafe Unmanaged<LayerSurface>.fromOpaque(dataPtr).takeUnretainedValue()
          target.onConfigure(serial: serial, width: width, height: height)
        }
      },
      closed: { data, _ in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let target = unsafe Unmanaged<LayerSurface>.fromOpaque(dataPtr).takeUnretainedValue()
          target.onClosedEvent()
        }
      }
    )

    static var layerSurfaceFractionalScale = unsafe wp_fractional_scale_v1_listener(
      preferred_scale: { data, _, scale in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let target = unsafe Unmanaged<LayerSurface>.fromOpaque(dataPtr).takeUnretainedValue()
          target.onFractionalScale(numerator: scale)
        }
      }
    )

    static var layerSurfaceFrameCallback = unsafe wl_callback_listener(
      done: { data, callback, _ in
        if let callback = unsafe callback {
          unsafe wl_callback_destroy(callback)
        }
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let target = unsafe Unmanaged<LayerSurface>.fromOpaque(dataPtr).takeUnretainedValue()
          target.onFrameCallbackDone()
        }
      }
    )

    static var dataDevice = unsafe wl_data_device_listener(
      data_offer: { data, _, offer in
        guard let data = unsafe data, let offer = unsafe offer else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        nonisolated(unsafe) let offerPtr: OpaquePointer = unsafe offer
        MainActor.assumeIsolated {
          let clipboard = unsafe Unmanaged<WaylandClipboard>.fromOpaque(dataPtr)
            .takeUnretainedValue()
          unsafe clipboard.onDataOffer(offerPtr)
        }
      },
      enter: { _, _, _, _, _, _, _ in },
      leave: { _, _ in },
      motion: { _, _, _, _, _ in },
      drop: { _, _ in },
      selection: { data, _, offer in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        nonisolated(unsafe) let offerPtr: OpaquePointer? = unsafe offer
        MainActor.assumeIsolated {
          let clipboard = unsafe Unmanaged<WaylandClipboard>.fromOpaque(dataPtr)
            .takeUnretainedValue()
          unsafe clipboard.onSelection(offerPtr)
        }
      }
    )

    static var dataOffer = unsafe wl_data_offer_listener(
      offer: { data, offer, mimeType in
        guard let data = unsafe data, let offer = unsafe offer, let mimeType = unsafe mimeType
        else { return }
        let mime = unsafe String(cString: mimeType)
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        nonisolated(unsafe) let offerPtr: OpaquePointer = unsafe offer
        MainActor.assumeIsolated {
          let clipboard = unsafe Unmanaged<WaylandClipboard>.fromOpaque(dataPtr)
            .takeUnretainedValue()
          unsafe clipboard.onOfferMime(offerPtr, mimeType: mime)
        }
      },
      source_actions: { _, _, _ in },
      action: { _, _, _ in }
    )

    static var dataSource = unsafe wl_data_source_listener(
      target: { _, _, _ in },
      send: { data, _, mimeType, fd in
        guard let data = unsafe data, let mimeType = unsafe mimeType else { return }
        let mime = unsafe String(cString: mimeType)
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let clipboard = unsafe Unmanaged<WaylandClipboard>.fromOpaque(dataPtr)
            .takeUnretainedValue()
          clipboard.onSourceSend(mimeType: mime, fd: fd)
        }
      },
      cancelled: { data, source in
        guard let data = unsafe data, let source = unsafe source else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        nonisolated(unsafe) let sourcePtr: OpaquePointer = unsafe source
        MainActor.assumeIsolated {
          let clipboard = unsafe Unmanaged<WaylandClipboard>.fromOpaque(dataPtr)
            .takeUnretainedValue()
          unsafe clipboard.onSourceCancelled(sourcePtr)
        }
      },
      dnd_drop_performed: { _, _ in },
      dnd_finished: { _, _ in },
      action: { _, _, _ in }
    )
  }
#endif
