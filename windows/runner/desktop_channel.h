#ifndef RUNNER_DESKTOP_CHANNEL_H_
#define RUNNER_DESKTOP_CHANNEL_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

void RegisterDesktopChannel(flutter::BinaryMessenger* messenger, HWND owner);

#endif  // RUNNER_DESKTOP_CHANNEL_H_
