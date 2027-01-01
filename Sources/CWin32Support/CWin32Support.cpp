#include "CWin32Support.h"

#if defined(_WIN32)

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif

#include <windows.h>
#include <dwrite.h>
#include <objbase.h>
#include <shobjidl.h>

#include <cmath>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

namespace {

template <typename T>
struct ComPtr {
  T *ptr = nullptr;
  ComPtr() = default;
  ~ComPtr() { reset(); }
  ComPtr(const ComPtr &) = delete;
  ComPtr &operator=(const ComPtr &) = delete;
  void reset() {
    if (ptr != nullptr) {
      ptr->Release();
      ptr = nullptr;
    }
  }
  T **put() {
    reset();
    return &ptr;
  }
  T *operator->() const { return ptr; }
  explicit operator bool() const { return ptr != nullptr; }
};

struct CoTaskMemStr {
  PWSTR ptr = nullptr;
  CoTaskMemStr() = default;
  ~CoTaskMemStr() {
    if (ptr != nullptr) {
      CoTaskMemFree(ptr);
      ptr = nullptr;
    }
  }
  CoTaskMemStr(const CoTaskMemStr &) = delete;
  CoTaskMemStr &operator=(const CoTaskMemStr &) = delete;
};

struct ComInitGuard {
  HRESULT result = E_FAIL;
  bool shouldUninitialize = false;
  explicit ComInitGuard(DWORD model) {
    result = CoInitializeEx(nullptr, model);
    shouldUninitialize = (result == S_OK || result == S_FALSE);
  }
  ~ComInitGuard() {
    if (shouldUninitialize) {
      CoUninitialize();
    }
  }
  ComInitGuard(const ComInitGuard &) = delete;
  ComInitGuard &operator=(const ComInitGuard &) = delete;
  bool ok() const { return SUCCEEDED(result); }
};

void writeUtf8Truncated(char *out, size_t cap, const std::string &text) {
  if (out == nullptr || cap == 0) {
    return;
  }
  size_t copyLen = text.size();
  if (copyLen >= cap) {
    copyLen = cap - 1;
  }
  if (copyLen > 0) {
    std::memcpy(out, text.data(), copyLen);
  }
  out[copyLen] = '\0';
}

bool writeUtf8Exact(char *out, size_t cap, const std::string &text) {
  if (out == nullptr || cap == 0 || text.size() + 1 > cap) {
    return false;
  }
  if (!text.empty()) {
    std::memcpy(out, text.data(), text.size());
  }
  out[text.size()] = '\0';
  return true;
}

std::string formatHResult(const char *action, HRESULT hr) {
  char buffer[256];
  std::snprintf(buffer, sizeof(buffer), "%s failed (HRESULT 0x%08lX)", action, static_cast<unsigned long>(hr));
  return std::string(buffer);
}

std::wstring utf8ToWide(const char *utf8) {
  if (utf8 == nullptr || utf8[0] == '\0') {
    return std::wstring();
  }
  int len = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8, -1, nullptr, 0);
  if (len <= 0) {
    return std::wstring();
  }
  std::wstring result(static_cast<size_t>(len), L'\0');
  int written = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8, -1, &result[0], len);
  if (written <= 0) {
    return std::wstring();
  }
  if (!result.empty() && result.back() == L'\0') {
    result.pop_back();
  }
  return result;
}

std::string wideToUtf8(const wchar_t *wide) {
  if (wide == nullptr || wide[0] == L'\0') {
    return std::string();
  }
  int len = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, wide, -1, nullptr, 0, nullptr, nullptr);
  if (len <= 0) {
    return std::string();
  }
  std::string result(static_cast<size_t>(len), '\0');
  int written = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, wide, -1, &result[0], len, nullptr, nullptr);
  if (written <= 0) {
    return std::string();
  }
  if (!result.empty() && result.back() == '\0') {
    result.pop_back();
  }
  return result;
}

bool readLocalizedString(IDWriteLocalizedStrings *strings, UINT32 index, std::wstring &out) {
  UINT32 length = 0;
  if (FAILED(strings->GetStringLength(index, &length))) {
    return false;
  }
  std::wstring buffer(static_cast<size_t>(length) + 1, L'\0');
  if (FAILED(strings->GetString(index, &buffer[0], length + 1))) {
    return false;
  }
  buffer.resize(length);
  out = std::move(buffer);
  return true;
}

bool buildFilterSpecs(
  const PortableSwiftUIWin32FileFilter *filters,
  size_t filter_count,
  std::vector<std::wstring> &labelStorage,
  std::vector<std::wstring> &patternStorage,
  std::vector<COMDLG_FILTERSPEC> &specs) {
  if (filters == nullptr || filter_count == 0) {
    return true;
  }
  labelStorage.reserve(filter_count);
  patternStorage.reserve(filter_count);
  specs.reserve(filter_count);
  for (size_t i = 0; i < filter_count; ++i) {
    if (filters[i].label_utf8 == nullptr || filters[i].pattern_utf8 == nullptr) {
      continue;
    }
    std::wstring label = utf8ToWide(filters[i].label_utf8);
    std::wstring pattern = utf8ToWide(filters[i].pattern_utf8);
    if (label.empty() || pattern.empty()) {
      continue;
    }
    labelStorage.push_back(std::move(label));
    patternStorage.push_back(std::move(pattern));
    COMDLG_FILTERSPEC spec{};
    spec.pszName = labelStorage.back().c_str();
    spec.pszSpec = patternStorage.back().c_str();
    specs.push_back(spec);
  }
  return true;
}

HRESULT applyCommonDialogOptions(
  IFileDialog *dialog,
  FILEOPENDIALOGOPTIONS extraOptions,
  const char *title_utf8,
  const char *default_dir_utf8,
  const PortableSwiftUIWin32FileFilter *filters,
  size_t filter_count,
  bool includeFilters) {
  FILEOPENDIALOGOPTIONS current = 0;
  HRESULT hr = dialog->GetOptions(&current);
  if (FAILED(hr)) {
    return hr;
  }
  hr = dialog->SetOptions(current | FOS_FORCEFILESYSTEM | extraOptions);
  if (FAILED(hr)) {
    return hr;
  }
  if (title_utf8 != nullptr && title_utf8[0] != '\0') {
    std::wstring title = utf8ToWide(title_utf8);
    if (!title.empty()) {
      hr = dialog->SetTitle(title.c_str());
      if (FAILED(hr)) {
        return hr;
      }
    }
  }
  if (default_dir_utf8 != nullptr && default_dir_utf8[0] != '\0') {
    std::wstring dir = utf8ToWide(default_dir_utf8);
    if (!dir.empty()) {
      ComPtr<IShellItem> folder;
      if (SUCCEEDED(SHCreateItemFromParsingName(dir.c_str(), nullptr, IID_PPV_ARGS(folder.put())))) {
        hr = dialog->SetFolder(folder.ptr);
        if (FAILED(hr)) {
          return hr;
        }
      }
    }
  }
  if (includeFilters && filters != nullptr && filter_count > 0) {
    std::vector<std::wstring> labels;
    std::vector<std::wstring> patterns;
    std::vector<COMDLG_FILTERSPEC> specs;
    buildFilterSpecs(filters, filter_count, labels, patterns, specs);
    if (!specs.empty()) {
      hr = dialog->SetFileTypes(static_cast<UINT>(specs.size()), specs.data());
      if (FAILED(hr)) {
        return hr;
      }
    }
  }
  return S_OK;
}

}  // namespace

extern "C" int portableswiftui_dwrite_find_font(
  const char *family_utf8,
  int weight,
  char *out_path_utf8,
  size_t out_path_cap,
  int *out_face_index,
  char *out_found_utf8,
  size_t out_found_cap) {
  if (out_path_utf8 != nullptr && out_path_cap > 0) {
    out_path_utf8[0] = '\0';
  }
  if (out_found_utf8 != nullptr && out_found_cap > 0) {
    out_found_utf8[0] = '\0';
  }
  if (out_face_index != nullptr) {
    *out_face_index = 0;
  }
  if (family_utf8 == nullptr || family_utf8[0] == '\0' || out_path_utf8 == nullptr
      || out_path_cap == 0 || out_face_index == nullptr) {
    return 1;
  }

  std::wstring targetFamily = utf8ToWide(family_utf8);
  if (targetFamily.empty()) {
    return 1;
  }

  ComPtr<IDWriteFactory> factory;
  HRESULT hr = DWriteCreateFactory(
    DWRITE_FACTORY_TYPE_SHARED,
    __uuidof(IDWriteFactory),
    reinterpret_cast<IUnknown **>(factory.put()));
  if (FAILED(hr)) {
    writeUtf8Truncated(out_found_utf8, out_found_cap, formatHResult("DWriteCreateFactory", hr));
    return 1;
  }

  ComPtr<IDWriteFontCollection> collection;
  hr = factory->GetSystemFontCollection(collection.put(), FALSE);
  if (FAILED(hr)) {
    writeUtf8Truncated(out_found_utf8, out_found_cap, formatHResult("GetSystemFontCollection", hr));
    return 1;
  }

  UINT32 familyIndex = 0;
  BOOL exists = FALSE;
  hr = collection->FindFamilyName(targetFamily.c_str(), &familyIndex, &exists);
  if (FAILED(hr) || !exists) {
    return 1;
  }

  ComPtr<IDWriteFontFamily> fontFamily;
  hr = collection->GetFontFamily(familyIndex, fontFamily.put());
  if (FAILED(hr)) {
    writeUtf8Truncated(out_found_utf8, out_found_cap, formatHResult("GetFontFamily", hr));
    return 1;
  }

  // FindFamilyName is case-insensitive; require an exact family name match.
  ComPtr<IDWriteLocalizedStrings> familyNames;
  hr = fontFamily->GetFamilyNames(familyNames.put());
  if (FAILED(hr)) {
    return 1;
  }
  bool exactFamilyMatch = false;
  std::string firstFamilyName;
  UINT32 nameCount = familyNames->GetCount();
  for (UINT32 i = 0; i < nameCount; ++i) {
    std::wstring name;
    if (readLocalizedString(familyNames.ptr, i, name)) {
      if (firstFamilyName.empty()) {
        firstFamilyName = wideToUtf8(name.c_str());
      }
      if (name == targetFamily) {
        exactFamilyMatch = true;
        break;
      }
    }
  }
  if (!exactFamilyMatch) {
    writeUtf8Truncated(out_found_utf8, out_found_cap, firstFamilyName);
    return 1;
  }

  UINT32 fontCount = fontFamily->GetFontCount();
  bool sawSimulatedMatch = false;
  int closestNormalWeight = -1;
  int closestDistance = 10000;

  for (UINT32 i = 0; i < fontCount; ++i) {
    ComPtr<IDWriteFont> font;
    if (FAILED(fontFamily->GetFont(i, font.put()))) {
      continue;
    }
    if (font->GetStyle() != DWRITE_FONT_STYLE_NORMAL) {
      continue;
    }
    int fontWeight = static_cast<int>(font->GetWeight());
    DWRITE_FONT_SIMULATIONS simulations = font->GetSimulations();
    if (simulations != DWRITE_FONT_SIMULATIONS_NONE) {
      if (fontWeight == weight) {
        sawSimulatedMatch = true;
      }
      continue;
    }
    if (fontWeight != weight) {
      int distance = std::abs(fontWeight - weight);
      if (distance < closestDistance) {
        closestDistance = distance;
        closestNormalWeight = fontWeight;
      }
      continue;
    }

    ComPtr<IDWriteFontFace> face;
    if (FAILED(font->CreateFontFace(face.put()))) {
      continue;
    }
    UINT32 fileCount = 0;
    if (FAILED(face->GetFiles(&fileCount, nullptr)) || fileCount == 0) {
      continue;
    }
    std::vector<IDWriteFontFile *> files(fileCount, nullptr);
    hr = face->GetFiles(&fileCount, files.data());
    if (FAILED(hr) || fileCount == 0 || files[0] == nullptr) {
      for (IDWriteFontFile *f : files) {
        if (f != nullptr) {
          f->Release();
        }
      }
      continue;
    }
    struct FileListGuard {
      std::vector<IDWriteFontFile *> &files;
      ~FileListGuard() {
        for (IDWriteFontFile *f : files) {
          if (f != nullptr) {
            f->Release();
          }
        }
      }
    } filesGuard{files};

    const void *refKey = nullptr;
    UINT32 refKeySize = 0;
    if (FAILED(files[0]->GetReferenceKey(&refKey, &refKeySize))) {
      continue;
    }
    ComPtr<IDWriteFontFileLoader> loader;
    if (FAILED(files[0]->GetLoader(loader.put()))) {
      continue;
    }
    ComPtr<IDWriteLocalFontFileLoader> localLoader;
    if (FAILED(loader->QueryInterface(
          __uuidof(IDWriteLocalFontFileLoader),
          reinterpret_cast<void **>(localLoader.put())))) {
      continue;
    }
    UINT32 pathLen = 0;
    if (FAILED(localLoader->GetFilePathLengthFromKey(refKey, refKeySize, &pathLen))) {
      continue;
    }
    std::wstring pathBuf(static_cast<size_t>(pathLen) + 1, L'\0');
    if (FAILED(localLoader->GetFilePathFromKey(refKey, refKeySize, &pathBuf[0], pathLen + 1))) {
      continue;
    }
    std::string utf8Path = wideToUtf8(pathBuf.c_str());
    if (utf8Path.empty() || !writeUtf8Exact(out_path_utf8, out_path_cap, utf8Path)) {
      writeUtf8Truncated(out_found_utf8, out_found_cap, "font file path exceeds output buffer");
      return 1;
    }
    *out_face_index = static_cast<int>(face->GetIndex());
    return 0;
  }

  if (sawSimulatedMatch) {
    writeUtf8Truncated(
      out_found_utf8, out_found_cap,
      std::string("a lighter face of ") + family_utf8 + ", to be thickened");
  } else if (closestNormalWeight >= 0) {
    char detail[256];
    std::snprintf(detail, sizeof(detail), "%s of weight %d", family_utf8, closestNormalWeight);
    writeUtf8Truncated(out_found_utf8, out_found_cap, detail);
  } else {
    writeUtf8Truncated(out_found_utf8, out_found_cap, firstFamilyName);
  }
  return 1;
}

extern "C" int portableswiftui_win32_open_file_dialog(
  const char *title_utf8,
  const char *default_dir_utf8,
  int allows_multiple,
  int can_choose_directories,
  const PortableSwiftUIWin32FileFilter *filters,
  size_t filter_count,
  char *out_paths_utf8,
  size_t out_paths_cap,
  size_t *out_path_count,
  char *out_error_utf8,
  size_t out_error_cap) {
  if (out_paths_utf8 != nullptr && out_paths_cap > 0) {
    out_paths_utf8[0] = '\0';
  }
  if (out_path_count != nullptr) {
    *out_path_count = 0;
  }
  if (out_error_utf8 != nullptr && out_error_cap > 0) {
    out_error_utf8[0] = '\0';
  }
  if (out_paths_utf8 == nullptr || out_paths_cap < 2 || out_path_count == nullptr) {
    writeUtf8Truncated(out_error_utf8, out_error_cap, "invalid output buffer for open dialog");
    return -1;
  }

  ComInitGuard com(COINIT_APARTMENTTHREADED);
  if (!com.ok()) {
    writeUtf8Truncated(out_error_utf8, out_error_cap, formatHResult("CoInitializeEx", com.result));
    return -1;
  }

  ComPtr<IFileOpenDialog> dialog;
  HRESULT hr = CoCreateInstance(
    CLSID_FileOpenDialog, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(dialog.put()));
  if (FAILED(hr)) {
    writeUtf8Truncated(out_error_utf8, out_error_cap, formatHResult("CoCreateInstance(IFileOpenDialog)", hr));
    return -1;
  }

  FILEOPENDIALOGOPTIONS extraOptions = 0;
  if (allows_multiple != 0) {
    extraOptions |= FOS_ALLOWMULTISELECT;
  }
  if (can_choose_directories != 0) {
    extraOptions |= FOS_PICKFOLDERS;
  }
  hr = applyCommonDialogOptions(
    dialog.ptr, extraOptions, title_utf8, default_dir_utf8, filters, filter_count,
    can_choose_directories == 0);
  if (FAILED(hr)) {
    writeUtf8Truncated(out_error_utf8, out_error_cap, formatHResult("configuring open dialog", hr));
    return -1;
  }

  hr = dialog->Show(nullptr);
  if (hr == HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
    return 1;
  }
  if (FAILED(hr)) {
    writeUtf8Truncated(out_error_utf8, out_error_cap, formatHResult("IFileOpenDialog::Show", hr));
    return -1;
  }

  ComPtr<IShellItemArray> items;
  hr = dialog->GetResults(items.put());
  if (FAILED(hr)) {
    writeUtf8Truncated(out_error_utf8, out_error_cap, formatHResult("IFileOpenDialog::GetResults", hr));
    return -1;
  }

  DWORD itemCount = 0;
  hr = items->GetCount(&itemCount);
  if (FAILED(hr)) {
    writeUtf8Truncated(out_error_utf8, out_error_cap, formatHResult("IShellItemArray::GetCount", hr));
    return -1;
  }

  size_t writeOffset = 0;
  for (DWORD i = 0; i < itemCount; ++i) {
    ComPtr<IShellItem> item;
    hr = items->GetItemAt(i, item.put());
    if (FAILED(hr)) {
      writeUtf8Truncated(out_error_utf8, out_error_cap, formatHResult("IShellItemArray::GetItemAt", hr));
      return -1;
    }
    CoTaskMemStr rawPath;
    hr = item->GetDisplayName(SIGDN_FILESYSPATH, &rawPath.ptr);
    if (FAILED(hr) || rawPath.ptr == nullptr) {
      writeUtf8Truncated(out_error_utf8, out_error_cap, formatHResult("IShellItem::GetDisplayName", hr));
      return -1;
    }
    std::string utf8Path = wideToUtf8(rawPath.ptr);
    // Reserve space for the string, its NUL separator, and the terminating extra NUL.
    if (utf8Path.size() + 2 > out_paths_cap - writeOffset) {
      writeUtf8Truncated(
        out_error_utf8, out_error_cap, "selected paths exceed output buffer capacity");
      return -1;
    }
    std::memcpy(out_paths_utf8 + writeOffset, utf8Path.data(), utf8Path.size());
    writeOffset += utf8Path.size();
    out_paths_utf8[writeOffset++] = '\0';
  }
  out_paths_utf8[writeOffset] = '\0';
  *out_path_count = static_cast<size_t>(itemCount);
  return 0;
}

extern "C" int portableswiftui_win32_save_file_dialog(
  const char *title_utf8,
  const char *default_dir_utf8,
  const char *suggested_name_utf8,
  const PortableSwiftUIWin32FileFilter *filters,
  size_t filter_count,
  char *out_path_utf8,
  size_t out_path_cap,
  char *out_error_utf8,
  size_t out_error_cap) {
  if (out_path_utf8 != nullptr && out_path_cap > 0) {
    out_path_utf8[0] = '\0';
  }
  if (out_error_utf8 != nullptr && out_error_cap > 0) {
    out_error_utf8[0] = '\0';
  }
  if (out_path_utf8 == nullptr || out_path_cap == 0) {
    writeUtf8Truncated(out_error_utf8, out_error_cap, "invalid output buffer for save dialog");
    return -1;
  }

  ComInitGuard com(COINIT_APARTMENTTHREADED);
  if (!com.ok()) {
    writeUtf8Truncated(out_error_utf8, out_error_cap, formatHResult("CoInitializeEx", com.result));
    return -1;
  }

  ComPtr<IFileSaveDialog> dialog;
  HRESULT hr = CoCreateInstance(
    CLSID_FileSaveDialog, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(dialog.put()));
  if (FAILED(hr)) {
    writeUtf8Truncated(out_error_utf8, out_error_cap, formatHResult("CoCreateInstance(IFileSaveDialog)", hr));
    return -1;
  }

  hr = applyCommonDialogOptions(
    dialog.ptr, 0, title_utf8, default_dir_utf8, filters, filter_count, true);
  if (FAILED(hr)) {
    writeUtf8Truncated(out_error_utf8, out_error_cap, formatHResult("configuring save dialog", hr));
    return -1;
  }

  if (suggested_name_utf8 != nullptr && suggested_name_utf8[0] != '\0') {
    std::wstring name = utf8ToWide(suggested_name_utf8);
    if (!name.empty()) {
      hr = dialog->SetFileName(name.c_str());
      if (FAILED(hr)) {
        writeUtf8Truncated(out_error_utf8, out_error_cap, formatHResult("IFileSaveDialog::SetFileName", hr));
        return -1;
      }
    }
  }

  hr = dialog->Show(nullptr);
  if (hr == HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
    return 1;
  }
  if (FAILED(hr)) {
    writeUtf8Truncated(out_error_utf8, out_error_cap, formatHResult("IFileSaveDialog::Show", hr));
    return -1;
  }

  ComPtr<IShellItem> item;
  hr = dialog->GetResult(item.put());
  if (FAILED(hr)) {
    writeUtf8Truncated(out_error_utf8, out_error_cap, formatHResult("IFileSaveDialog::GetResult", hr));
    return -1;
  }

  CoTaskMemStr rawPath;
  hr = item->GetDisplayName(SIGDN_FILESYSPATH, &rawPath.ptr);
  if (FAILED(hr) || rawPath.ptr == nullptr) {
    writeUtf8Truncated(out_error_utf8, out_error_cap, formatHResult("IShellItem::GetDisplayName", hr));
    return -1;
  }

  std::string utf8Path = wideToUtf8(rawPath.ptr);
  if (!writeUtf8Exact(out_path_utf8, out_path_cap, utf8Path)) {
    writeUtf8Truncated(out_error_utf8, out_error_cap, "selected path exceeds output buffer capacity");
    return -1;
  }
  return 0;
}

#endif  // defined(_WIN32)
