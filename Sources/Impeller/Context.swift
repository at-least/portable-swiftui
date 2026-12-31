import CImpeller
import CVulkan

/// The connection to the graphics device. impeller.h documents contexts as thread-safe and expensive to create.
@safe
public final class Context: Sendable {
  nonisolated(unsafe) let pointer: OpaquePointer

  private init(owning pointer: OpaquePointer) { unsafe self.pointer = unsafe pointer }

  deinit { unsafe ImpellerContextRelease(pointer) }

  /// A context on Vulkan with nothing asked of it for a window.
  @MainActor
  public static func offscreen() throws(ImpellerError) -> Context {
    try vulkan(instanceExtensions: [])
  }

  /// `instanceExtensions` are enabled beside those that Impeller enables by itself.
  @MainActor
  public static func vulkan(instanceExtensions: [String]) throws(ImpellerError) -> Context {
    VulkanInterposer.wantedInstanceExtensions = instanceExtensions
    var settings = unsafe ImpellerContextVulkanSettings(
      user_data: nil, proc_address_callback: interposedProcAddress,
      enable_vulkan_validation: false)
    let pointer = unsafe ImpellerContextCreateVulkanNew(headerVersion, &settings)
    return unsafe Context(owning: try created(pointer, by: "ImpellerContextCreateVulkanNew"))
  }

  /// The instance extensions that Impeller asked for by itself when the newest context was made.
  @MainActor
  public static var instanceExtensionsOfImpeller: [String] {
    VulkanInterposer.impellersInstanceExtensions
  }

  /// The context's `VkInstance`, which a window's surface has to be created from.
  @unsafe
  public func vulkanInstance() throws(ImpellerError) -> OpaquePointer {
    var info = unsafe ImpellerContextVulkanInfo()
    let found = unsafe ImpellerContextGetVulkanInfo(pointer, &info)
    try succeeded(found, in: "ImpellerContextGetVulkanInfo")
    return unsafe try created(OpaquePointer(info.vk_instance), by: "ImpellerContextGetVulkanInfo")
  }

  /// The driver's name for its device; lavapipe's begins with "llvmpipe".
  public func vulkanDeviceName() throws(ImpellerError) -> String {
    var info = unsafe ImpellerContextVulkanInfo()
    let found = unsafe ImpellerContextGetVulkanInfo(pointer, &info)
    try succeeded(found, in: "ImpellerContextGetVulkanInfo")
    var properties = VkPhysicalDeviceProperties()
    unsafe vkGetPhysicalDeviceProperties(OpaquePointer(info.vk_physical_device), &properties)
    return withUnsafeBytes(of: &properties.deviceName) { bytes in
      unsafe String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }
  }
}

/// IMPELLER_VERSION of the header this was compiled with, which Swift does not import. Impeller refuses a context for
/// another version than its own.
private let headerVersion: UInt32 =
  UInt32(IMPELLER_VERSION_VARIANT) << 29 | UInt32(IMPELLER_VERSION_MAJOR) << 22
  | UInt32(IMPELLER_VERSION_MINOR) << 12 | UInt32(IMPELLER_VERSION_PATCH)
