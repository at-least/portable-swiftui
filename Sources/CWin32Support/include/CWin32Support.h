#ifndef C_WIN32_SUPPORT_H
#define C_WIN32_SUPPORT_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

#if defined(_WIN32)

/// Looks up an installed DirectWrite font face matching `family_utf8`, `weight` (OpenType 100..900),
/// normal style, and no synthetic simulations (matching Linux Fontconfig's FC_EMBOLDEN rejection).
///
/// Returns 0 on exact match (populating `out_path_utf8` and `*out_face_index`).
/// Returns nonzero when no exact match is found or on error; when available, `out_found_utf8` describes what
/// DirectWrite offered instead (or empty string if nothing was found).
int portableswiftui_dwrite_find_font(
  const char *_Nonnull family_utf8,
  int weight,
  char *_Nonnull out_path_utf8,
  size_t out_path_cap,
  int *_Nonnull out_face_index,
  char *_Nonnull out_found_utf8,
  size_t out_found_cap);

/// Filter entry for Win32 common item dialogs.
/// Both strings are NUL-terminated UTF-8. `pattern_utf8` is a semicolon-delimited Win32 spec such as "*.png;*.jpg".
typedef struct PortableSwiftUIWin32FileFilter {
  const char *_Nonnull label_utf8;
  const char *_Nonnull pattern_utf8;
} PortableSwiftUIWin32FileFilter;

/// Opens a Win32 IFileOpenDialog (STA COM) and writes NUL-separated UTF-8 filesystem paths into `out_paths_utf8`,
/// terminated by an extra NUL (double-NUL terminator). `*out_path_count` receives the number of selected paths.
///
/// Returns:
///   0  = user selected one or more items
///   1  = user cancelled the dialog
///  -1  = error (`out_error_utf8` populated with a NUL-terminated UTF-8 message)
int portableswiftui_win32_open_file_dialog(
  const char *_Nullable title_utf8,
  const char *_Nullable default_dir_utf8,
  int allows_multiple,
  int can_choose_directories,
  const PortableSwiftUIWin32FileFilter *_Nullable filters,
  size_t filter_count,
  char *_Nonnull out_paths_utf8,
  size_t out_paths_cap,
  size_t *_Nonnull out_path_count,
  char *_Nonnull out_error_utf8,
  size_t out_error_cap);

/// Opens a Win32 IFileSaveDialog (STA COM) and writes the selected UTF-8 filesystem path into `out_path_utf8`.
///
/// Returns:
///   0  = user selected a save path
///   1  = user cancelled the dialog
///  -1  = error (`out_error_utf8` populated with a NUL-terminated UTF-8 message)
int portableswiftui_win32_save_file_dialog(
  const char *_Nullable title_utf8,
  const char *_Nullable default_dir_utf8,
  const char *_Nullable suggested_name_utf8,
  const PortableSwiftUIWin32FileFilter *_Nullable filters,
  size_t filter_count,
  char *_Nonnull out_path_utf8,
  size_t out_path_cap,
  char *_Nonnull out_error_utf8,
  size_t out_error_cap);

#endif  // defined(_WIN32)

#ifdef __cplusplus
}  // extern "C"
#endif

#endif  // C_WIN32_SUPPORT_H
