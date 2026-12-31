#ifndef C_DISPATCH_MAIN_QUEUE_H
#define C_DISPATCH_MAIN_QUEUE_H

#if defined(__linux__)
#include <sys/eventfd.h>
#include <sys/timerfd.h>

// libdispatch exports these two for CoreFoundation's run loop and declares them in no installed header. They let a loop
// that is not dispatch's own serve the main queue, and with it Swift's main actor.

/// The eventfd that libdispatch writes when the main queue has work.
int _dispatch_get_main_queue_handle_4CF(void);
/// Runs what waits in the main queue. The argument is unused.
void _dispatch_main_queue_callback_4CF(void *_Nullable message);
#elif defined(_WIN32)
// libdispatch exports these two for CoreFoundation's run loop and declares them in no installed header. They let a
// Win32 message loop serve the main queue, and with it Swift's main actor.

/// The Windows HANDLE that libdispatch signals when the main queue has work.
void *_Nullable _dispatch_get_main_queue_handle_4CF(void);
/// Runs what waits in the main queue. The argument is unused.
void _dispatch_main_queue_callback_4CF(void *_Nullable message);
#endif

#endif
