import CImpeller
import CVulkan

@safe
@MainActor
public final class VulkanSwapchain {
  private let handle: MainThreadHandle
  private nonisolated(unsafe) let surface: OpaquePointer

  /// What the window measures in pixels. Updates Impeller's swapchain surface size directly via
  /// `ImpellerVulkanSwapchainUpdateSurfaceSize` and tracks the size for surfaces whose Vulkan
  /// `currentExtent` stays undefined. A size equal to the one last sent is kept and not sent again: a window asks
  /// for its size before every frame, and each call has Impeller rebuild its swapchain.
  public var size: PixelSize {
    get { unsafe VulkanInterposer.windows[surface]?.size ?? PixelSize(width: 0, height: 0) }
    set {
      let sent = unsafe VulkanInterposer.windows[surface]?.size
      unsafe VulkanInterposer.windows[surface]?.size = newValue
      guard sent != newValue else { return }
      sizeSends += 1
      var cSize = ImpellerISize(width: Int64(newValue.width), height: Int64(newValue.height))
      unsafe ImpellerVulkanSwapchainUpdateSurfaceSize(handle.pointer, &cSize)
    }
  }

  /// How many sizes were sent to Impeller, the one of `init` included.
  public private(set) var sizeSends = 0

  /// The size of the images that the window is shown from; nil before the first.
  public var imageSize: PixelSize? { unsafe VulkanInterposer.windows[surface]?.swapchainExtent }

  /// The `VkSwapchainCreateInfoKHR.compositeAlpha` of that swapchain; nil before the first.
  public var compositeAlpha: UInt32? {
    unsafe VulkanInterposer.windows[surface]?.swapchainCompositeAlpha
  }

  /// Takes over the `VkSurfaceKHR`, made from the context's own instance, and destroys it with itself. Where
  /// `isTransparent`, the swapchain blends by its images' alpha, if the surface can.
  @unsafe
  public init(
    context: Context, surface: OpaquePointer, size: PixelSize, isTransparent: Bool = false
  ) throws(ImpellerError) {
    unsafe VulkanInterposer.windows[surface] = VulkanInterposer.Window(
      size: size, isTransparent: isTransparent)
    guard
      let pointer = unsafe ImpellerVulkanSwapchainCreateNew(
        context.pointer, UnsafeMutableRawPointer(surface))
    else {
      unsafe VulkanInterposer.windows[surface] = nil
      throw .refused(function: "ImpellerVulkanSwapchainCreateNew")
    }
    var cSize = ImpellerISize(width: Int64(size.width), height: Int64(size.height))
    unsafe ImpellerVulkanSwapchainUpdateSurfaceSize(pointer, &cSize)
    sizeSends = 1
    unsafe self.surface = unsafe surface
    let key = Int(bitPattern: surface)
    unsafe handle = MainThreadHandle(pointer) { pointer in
      unsafe ImpellerVulkanSwapchainRelease(pointer)
      MainActor.assumeIsolated {
        unsafe VulkanInterposer.windows = unsafe VulkanInterposer.windows.filter {
          unsafe Int(bitPattern: $0.key) != key
        }
      }
    }
  }

  /// The next surface to draw on. Waits, without a bound, until the window system gives an image back, so it is not
  /// called for a window that is not seen.
  public func nextSurface() throws(ImpellerError) -> WindowSurface {
    let pointer = unsafe ImpellerVulkanSwapchainAcquireNextSurfaceNew(handle.pointer)
    let created = unsafe try created(pointer, by: "ImpellerVulkanSwapchainAcquireNextSurfaceNew")
    return unsafe WindowSurface(MainThreadHandle(created) { unsafe ImpellerSurfaceRelease($0) })
  }

  /// A swapchain on a surface of VK_EXT_headless_surface, which leaves the size to the program as Wayland's does, for
  /// checks on a machine with no Wayland. The context has to be made with "VK_EXT_headless_surface".
  public static func headless(context: Context, size: PixelSize) throws(ImpellerError)
    -> VulkanSwapchain
  {
    let instance = unsafe try context.vulkanInstance()
    guard let address = unsafe vkGetInstanceProcAddr(instance, "vkCreateHeadlessSurfaceEXT")
    else {
      throw .refused(function: "vkGetInstanceProcAddr(\"vkCreateHeadlessSurfaceEXT\")")
    }
    let create = unsafe unsafeBitCast(address, to: PFN_vkCreateHeadlessSurfaceEXT.self)
    var info = unsafe VkHeadlessSurfaceCreateInfoEXT()
    unsafe info.sType = VK_STRUCTURE_TYPE_HEADLESS_SURFACE_CREATE_INFO_EXT
    var surface: VkSurfaceKHR?
    guard unsafe create(instance, &info, nil, &surface) == VK_SUCCESS,
      let surface = unsafe surface
    else {
      throw .refused(function: "vkCreateHeadlessSurfaceEXT")
    }
    return unsafe try VulkanSwapchain(context: context, surface: surface, size: size)
  }
}
