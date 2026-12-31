import CImpeller
import CVulkan
import Foundation

/// Stands between Impeller and the Vulkan loader for four functions, by the proc address callback that Impeller takes
/// them through. It makes up for what impeller.h leaves out: the instance extensions a context enables, and the size of
/// a swapchain.
///
/// Impeller begins each swapchain at 1x1 and learns the window's size from the surface's `currentExtent` alone, once
/// the driver calls the swapchain out of date. On Wayland `currentExtent` is undefined for ever and no driver calls a
/// swapchain out of date, so without this the window stays at 1x1; on X11 the first frame after a resize has the old
/// size. An Impeller that exports `KHRSwapchainVK::UpdateSurfaceSize` would need none of it.
///
/// Static, as the functions Vulkan is given carry no user data. On the main actor, as Impeller calls them on the
/// thread that makes the context or takes the next surface, which in this module is the main one.
@MainActor
enum VulkanInterposer {
  @unsafe
  struct Window {
    /// What the window measures now, set by `VulkanSwapchain`.
    var size: PixelSize
    var device: VkPhysicalDevice?
    var swapchain: VkSwapchainKHR?
    var swapchainExtent: PixelSize?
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

  /// Whether the swapchain was made for another size than its surface has now.
  static func isOutOfDate(_ swapchain: VkSwapchainKHR) -> Bool {
    guard
      let (surface, window) = unsafe windows.first(where: {
        unsafe $0.value.swapchain == swapchain
      }),
      let extent = unsafe window.swapchainExtent
    else { return false }
    var limits = VkSurfaceCapabilitiesKHR()
    guard
      unsafe vkGetPhysicalDeviceSurfaceCapabilitiesKHR(window.device, surface, &limits)
        == VK_SUCCESS
    else {
      return false  // The acquire that follows meets the same error and reports it.
    }
    let current = unsafe currentExtent(of: surface, limits: limits)
    return extent != PixelSize(width: Int(current.width), height: Int(current.height))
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
  case "vkAcquireNextImageKHR":
    unsafe unsafeBitCast(
      acquireNextImage as PFN_vkAcquireNextImageKHR, to: UnsafeMutableRawPointer.self)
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
    nonisolated(unsafe) let device: OpaquePointer? = unsafe device
    let extent = MainActor.assumeIsolated {
      unsafe VulkanInterposer.windows[surface]?.device = device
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
  let result = unsafe vkCreateSwapchainKHR(device, info, allocator, swapchain)
  if result == VK_SUCCESS, let info = unsafe info?.pointee, let made = unsafe swapchain?.pointee,
    let named = unsafe info.surface
  {
    let extent = unsafe PixelSize(
      width: Int(info.imageExtent.width), height: Int(info.imageExtent.height))
    nonisolated(unsafe) let surface: OpaquePointer = unsafe named
    nonisolated(unsafe) let made: OpaquePointer = unsafe made
    MainActor.assumeIsolated {
      unsafe VulkanInterposer.windows[surface]?.swapchain = made
      unsafe VulkanInterposer.windows[surface]?.swapchainExtent = extent
    }
  }
  return result
}

private func acquireNextImage(
  device: VkDevice?, swapchain: VkSwapchainKHR?, timeout: UInt64, semaphore: VkSemaphore?,
  fence: VkFence?,
  index: UnsafeMutablePointer<UInt32>?
) -> VkResult {
  nonisolated(unsafe) let asked: OpaquePointer? = unsafe swapchain
  let isOutOfDate = MainActor.assumeIsolated {
    unsafe asked.map { unsafe VulkanInterposer.isOutOfDate($0) } ?? false
  }
  // Before any image is taken, so that none is left behind; Impeller answers by making the swapchain anew.
  if isOutOfDate { return VK_ERROR_OUT_OF_DATE_KHR }
  return unsafe vkAcquireNextImageKHR(device, swapchain, timeout, semaphore, fence, index)
}
