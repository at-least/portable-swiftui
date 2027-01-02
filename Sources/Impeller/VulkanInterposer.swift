import CImpeller
import CVulkan
import Foundation

/// Stands between Impeller and the Vulkan loader for three functions (and on Windows a fourth, its surface formats),
/// via the proc address callback that Impeller takes them through:
/// - `vkCreateInstance`: appends caller-requested instance extensions to Impeller's own list.
/// - `vkGetPhysicalDeviceSurfaceCapabilitiesKHR`: supplies the window's size where the driver reports an undefined
///   `currentExtent` (`UINT32_MAX`, as on Wayland and headless surfaces).
/// - `vkCreateSwapchainKHR`: gives a transparent window's swapchain a `compositeAlpha` that blends, and records the
///   swapchain's chosen `imageSize` and `compositeAlpha`.
///
/// Swapchain resizing itself is driven directly through `ImpellerVulkanSwapchainUpdateSurfaceSize` in
/// `at-least/impeller-natives`.
///
/// Static, as the functions Vulkan is given carry no user data. On the main actor, as Impeller calls them on the
/// thread that makes the context or takes the next surface, which in this module is the main one.
@MainActor
enum VulkanInterposer {
  package struct SurfaceFormat: Equatable, Sendable {
    package var format: Int
    package var colorSpace: Int

    package init(format: Int, colorSpace: Int) {
      self.format = format
      self.colorSpace = colorSpace
    }
  }

  /// Mesa's Win32 GDI WSI advertises `R8G8B8A8_UNORM` even though its `BI_RGB` DIBSection blitter
  /// copies BGRA bytes without swizzling. Filtering out `R8G8B8A8_UNORM` when `B8G8R8A8_UNORM` is
  /// present in `VK_COLOR_SPACE_SRGB_NONLINEAR_KHR` steers Impeller onto the matching channel order.
  package nonisolated static func preferredWin32SurfaceFormats(_ formats: [SurfaceFormat])
    -> [SurfaceFormat]
  {
    let bgra8Unorm = Int(VK_FORMAT_B8G8R8A8_UNORM.rawValue)
    let rgba8Unorm = Int(VK_FORMAT_R8G8B8A8_UNORM.rawValue)
    let srgbNonlinear = Int(VK_COLOR_SPACE_SRGB_NONLINEAR_KHR.rawValue)
    guard formats.contains(SurfaceFormat(format: bgra8Unorm, colorSpace: srgbNonlinear)) else {
      return formats
    }
    return formats.filter { $0.format != rgba8Unorm }
  }

  /// The `compositeAlpha` of a swapchain, as the bits of `VkCompositeAlphaFlagBitsKHR`. A window that is not
  /// transparent keeps the one Impeller `requested`. A transparent one takes premultiplied, as Impeller draws, then
  /// inherit, as far as the surface `supported` them, and else opaque. Never postmultiplied, which would multiply
  /// Impeller's pixels by their alpha a second time.
  package nonisolated static func compositeAlpha(
    isTransparent: Bool, supported: UInt32, requested: UInt32
  ) -> UInt32 {
    guard isTransparent else { return requested }
    let preferred = [
      VK_COMPOSITE_ALPHA_PRE_MULTIPLIED_BIT_KHR,
      VK_COMPOSITE_ALPHA_INHERIT_BIT_KHR,
    ].map { UInt32($0.rawValue) }
    return preferred.first { supported & $0 != 0 }
      ?? UInt32(VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR.rawValue)
  }

  @unsafe
  struct Window {
    /// What the window measures now, set by `VulkanSwapchain`.
    var size: PixelSize
    var isTransparent: Bool
    /// `VkSurfaceCapabilitiesKHR.supportedCompositeAlpha`, as Impeller last asked it before making a swapchain.
    var supportedCompositeAlpha: UInt32 = 0
    var swapchainExtent: PixelSize?
    var swapchainCompositeAlpha: UInt32?
  }

  static var wantedInstanceExtensions: [String] = []
  static var impellersInstanceExtensions: [String] = []
  static var windows: [VkSurfaceKHR: Window] = unsafe [:]

  /// The size a swapchain of this surface should have: the driver's where it knows it, else the window's.
  static func currentExtent(of surface: VkSurfaceKHR, limits: VkSurfaceCapabilitiesKHR)
    -> VkExtent2D
  {
    guard limits.currentExtent.width == UInt32.max, let size = unsafe windows[surface]?.size
    else {
      return limits.currentExtent
    }
    let (least, most) = (limits.minImageExtent, limits.maxImageExtent)
    return VkExtent2D(
      width: min(max(UInt32(size.width), least.width), most.width),
      height: min(max(UInt32(size.height), least.height), most.height))
  }
}

func interposedProcAddress(
  instance: UnsafeMutableRawPointer?, name: UnsafePointer<CChar>,
  userData: UnsafeMutableRawPointer?
) -> UnsafeMutableRawPointer? {
  switch unsafe String(cString: name) {
  case "vkCreateInstance":
    unsafe unsafeBitCast(createInstance as PFN_vkCreateInstance, to: UnsafeMutableRawPointer.self)
  case "vkGetPhysicalDeviceSurfaceCapabilitiesKHR":
    unsafe unsafeBitCast(
      getSurfaceCapabilities as PFN_vkGetPhysicalDeviceSurfaceCapabilitiesKHR,
      to: UnsafeMutableRawPointer.self)
  case "vkCreateSwapchainKHR":
    unsafe unsafeBitCast(
      createSwapchain as PFN_vkCreateSwapchainKHR, to: UnsafeMutableRawPointer.self)
  #if os(Windows)
    case "vkGetPhysicalDeviceSurfaceFormatsKHR":
      unsafe unsafeBitCast(
        getSurfaceFormats as PFN_vkGetPhysicalDeviceSurfaceFormatsKHR,
        to: UnsafeMutableRawPointer.self)
  #endif
  default:
    unsafe unsafeBitCast(
      vkGetInstanceProcAddr(OpaquePointer(instance), name), to: UnsafeMutableRawPointer?.self)
  }
}

private func createInstance(
  info: UnsafePointer<VkInstanceCreateInfo>?, allocator: UnsafePointer<VkAllocationCallbacks>?,
  instance: UnsafeMutablePointer<VkInstance?>?
) -> VkResult {
  guard var info = unsafe info?.pointee else { return VK_ERROR_INITIALIZATION_FAILED }
  let own = unsafe (0..<Int(info.enabledExtensionCount)).compactMap { index in
    unsafe info.ppEnabledExtensionNames[index].map { unsafe String(cString: $0) }
  }
  let added = MainActor.assumeIsolated {
    VulkanInterposer.impellersInstanceExtensions = own
    return VulkanInterposer.wantedInstanceExtensions.filter { !own.contains($0) }
  }
  let names: [UnsafeMutablePointer<CChar>] = unsafe (own + added).map { text in
    let utf8 = text.utf8CString
    let buffer = UnsafeMutablePointer<CChar>.allocate(capacity: utf8.count)
    utf8.withUnsafeBufferPointer { source in
      if let base = source.baseAddress {
        unsafe buffer.initialize(from: base, count: utf8.count)
      }
    }
    return unsafe buffer
  }
  defer {
    for unsafe name in unsafe names {
      unsafe name.deallocate()
    }
  }
  return unsafe names.map { unsafe UnsafePointer($0) }.withUnsafeBufferPointer { names in
    unsafe info.enabledExtensionCount = UInt32(names.count)
    unsafe info.ppEnabledExtensionNames = names.baseAddress
    return unsafe vkCreateInstance(&info, allocator, instance)
  }
}

private func getSurfaceCapabilities(
  device: VkPhysicalDevice?, surface: VkSurfaceKHR?,
  capabilities: UnsafeMutablePointer<VkSurfaceCapabilitiesKHR>?
) -> VkResult {
  let result = unsafe vkGetPhysicalDeviceSurfaceCapabilitiesKHR(device, surface, capabilities)
  if result == VK_SUCCESS, let named = unsafe surface, let limits = unsafe capabilities?.pointee {
    nonisolated(unsafe) let surface: OpaquePointer = unsafe named
    let extent = MainActor.assumeIsolated {
      unsafe VulkanInterposer.windows[surface]?.supportedCompositeAlpha =
        limits.supportedCompositeAlpha
      return unsafe VulkanInterposer.currentExtent(of: surface, limits: limits)
    }
    unsafe capabilities?.pointee.currentExtent = extent
  }
  return result
}

private func createSwapchain(
  device: VkDevice?, info: UnsafePointer<VkSwapchainCreateInfoKHR>?,
  allocator: UnsafePointer<VkAllocationCallbacks>?,
  swapchain: UnsafeMutablePointer<VkSwapchainKHR?>?
) -> VkResult {
  guard var info = unsafe info?.pointee, let named = unsafe info.surface else {
    return VK_ERROR_INITIALIZATION_FAILED
  }
  nonisolated(unsafe) let surface: OpaquePointer = unsafe named
  let requested = UInt32(unsafe info.compositeAlpha.rawValue)
  let alpha = MainActor.assumeIsolated {
    guard let window = unsafe VulkanInterposer.windows[surface] else { return requested }
    return unsafe VulkanInterposer.compositeAlpha(
      isTransparent: window.isTransparent, supported: window.supportedCompositeAlpha,
      requested: requested)
  }
  unsafe info.compositeAlpha = VkCompositeAlphaFlagBitsKHR(rawValue: .init(alpha))
  let result = unsafe vkCreateSwapchainKHR(device, &info, allocator, swapchain)
  if result == VK_SUCCESS {
    let extent = unsafe PixelSize(
      width: Int(info.imageExtent.width), height: Int(info.imageExtent.height))
    MainActor.assumeIsolated {
      unsafe VulkanInterposer.windows[surface]?.swapchainExtent = extent
      unsafe VulkanInterposer.windows[surface]?.swapchainCompositeAlpha = alpha
    }
  }
  return result
}

#if os(Windows)
  private func getSurfaceFormats(
    device: VkPhysicalDevice?, surface: VkSurfaceKHR?,
    count: UnsafeMutablePointer<UInt32>?,
    formats: UnsafeMutablePointer<VkSurfaceFormatKHR>?
  ) -> VkResult {
    guard let countPtr = unsafe count else { return VK_ERROR_INITIALIZATION_FAILED }
    var rawCount: UInt32 = 0
    let countResult = unsafe vkGetPhysicalDeviceSurfaceFormatsKHR(device, surface, &rawCount, nil)
    guard countResult == VK_SUCCESS else { return countResult }

    var rawFormats = Array(
      repeating: VkSurfaceFormatKHR(),
      count: Int(rawCount))
    let readResult = rawFormats.withUnsafeMutableBufferPointer { buffer in
      unsafe vkGetPhysicalDeviceSurfaceFormatsKHR(device, surface, &rawCount, buffer.baseAddress)
    }
    guard readResult == VK_SUCCESS || readResult == VK_INCOMPLETE else { return readResult }

    let filtered = VulkanInterposer.preferredWin32SurfaceFormats(
      rawFormats.prefix(Int(rawCount)).map {
        VulkanInterposer.SurfaceFormat(
          format: Int($0.format.rawValue), colorSpace: Int($0.colorSpace.rawValue))
      })

    guard let outPtr = unsafe formats else {
      unsafe countPtr.pointee = UInt32(filtered.count)
      return VK_SUCCESS
    }

    let capacity = Int(unsafe countPtr.pointee)
    let written = min(capacity, filtered.count)
    for index in 0..<written {
      let item = filtered[index]
      unsafe outPtr[index] = VkSurfaceFormatKHR(
        format: VkFormat(rawValue: .init(item.format)),
        colorSpace: VkColorSpaceKHR(rawValue: .init(item.colorSpace)))
    }
    unsafe countPtr.pointee = UInt32(written)
    return written < filtered.count ? VK_INCOMPLETE : VK_SUCCESS
  }
#endif
