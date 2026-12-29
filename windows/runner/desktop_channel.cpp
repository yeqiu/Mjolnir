#include "desktop_channel.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <shellapi.h>
#include <shlobj.h>

#include <cstring>
#include <filesystem>
#include <string>
#include <variant>

namespace {
using Value = flutter::EncodableValue;

// CF_HDROP is Explorer's file clipboard format: UTF-16 names, double NUL.
bool CopyFileToClipboard(HWND owner, const std::wstring& path) {
  const size_t bytes = (path.size() + 2) * sizeof(wchar_t);
  HGLOBAL block = GlobalAlloc(GHND, sizeof(DROPFILES) + bytes);
  if (!block) return false;
  auto drop = static_cast<DROPFILES*>(GlobalLock(block));
  if (!drop) {
    GlobalFree(block);
    return false;
  }
  drop->pFiles = static_cast<DWORD>(sizeof(DROPFILES));
  drop->fWide = TRUE;
  std::memcpy(drop + 1, path.data(), path.size() * sizeof(wchar_t));
  GlobalUnlock(block);
  if (OpenClipboard(owner)) {
    const bool copied = EmptyClipboard() && SetClipboardData(CF_HDROP, block) != nullptr;
    CloseClipboard();
    if (copied) return true;  // The system now owns the block.
  }
  GlobalFree(block);
  return false;
}

bool OpenTarget(HWND owner, const std::wstring& target) {
  return reinterpret_cast<INT_PTR>(ShellExecuteW(
             owner, L"open", target.c_str(), nullptr, nullptr, SW_SHOWNORMAL)) > 32;
}
}  // namespace

void RegisterDesktopChannel(flutter::BinaryMessenger* messenger, HWND owner) {
  flutter::MethodChannel<Value> channel(
      messenger, "mjolnir/windows", &flutter::StandardMethodCodec::GetInstance());
  channel.SetMethodCallHandler([owner](const flutter::MethodCall<Value>& call,
                                       std::unique_ptr<flutter::MethodResult<Value>> result) {
    const auto arg = call.arguments();
    const auto text = arg ? std::get_if<std::string>(arg) : nullptr;
    if (!text || text->empty() || text->find('\0') != std::string::npos) {
      result->Success(Value(false));
      return;
    }
    const auto path = std::filesystem::u8path(*text);
    const auto& method = call.method_name();
    if (method == "openTarget") {
      const DWORD attributes = GetFileAttributesW(path.c_str());
      const bool allowed = *text == "https://github.com/Genymobile/scrcpy" ||
                           (attributes != INVALID_FILE_ATTRIBUTES &&
                            (attributes & FILE_ATTRIBUTE_DIRECTORY) != 0);
      result->Success(Value(allowed && OpenTarget(owner, path.native())));
    } else if (method == "setClipboardFile") {
      result->Success(Value(CopyFileToClipboard(owner, path.native())));
    } else if (method == "previewFile") {
      // A phone can supply arbitrary extensions. Never launch an executable,
      // shortcut, or script when the user double-clicks a gallery item.
      const std::wstring media = L"|.jpg|.jpeg|.png|.gif|.heic|.heif|.webp|.bmp|"
                                 L".mp4|.mov|.m4v|.webm|.3gp|.avi|.mkv|";
      auto ext = path.extension().wstring();
      CharLowerBuffW(ext.data(), static_cast<DWORD>(ext.size()));
      const bool allowed = !ext.empty() && ext.find(L'|') == std::wstring::npos &&
                           media.find(L"|" + ext + L"|") != std::wstring::npos;
      result->Success(Value(allowed && OpenTarget(owner, path.native())));
    } else {
      result->NotImplemented();
    }
  });
}
