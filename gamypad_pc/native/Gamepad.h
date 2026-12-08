#pragma once

#include <atomic>
#include <cstdint>
#include <deque>
#include <linux/input.h>
#include <map>
#include <mutex>
#include <set>
#include <string>
#include <thread>

using namespace std;

// One force-feedback event, flattened for the Dart FFI. Kept free of Linux
// structs so Dart only has to know six ints. Keep in step with
// `NativeRumbleEvent` in lib/src/device/gamepad_ffi.dart.
struct RumbleEvent {
    int32_t type;       // RumbleEventType
    int32_t effectId;   // Linux effect id (-1 for stop-all)
    int32_t strong;     // 0..65535
    int32_t weak;       // 0..65535
    int32_t durationMs; // 0 = until stopped
    int32_t delayMs;
};

enum RumbleEventType : int32_t {
    RUMBLE_START = 1,
    RUMBLE_STOP = 2,
    RUMBLE_REMOVE = 3,
    RUMBLE_STOP_ALL = 4,
};

class Gamepad {
public:
    Gamepad();
    ~Gamepad();

    void pressKey(const string& key);
    void releaseKey(const string& key);
    void setAxis(int type, int valueX, int valueY);
    void setTrigger(int code, int value);
    void setDpad(int xValue, int yValue);

    // Pops the oldest pending rumble event into `out`. Returns false when
    // there is none. Never blocks, safe to call from any thread.
    bool pollRumble(RumbleEvent* out);

private:
    int fd;
    std::map<string, int> keyMap;
    void emit(int type, int code, int value);
    void enableGamepad();

    // --- Force feedback -------------------------------------------------
    // One thread is the only reader of `fd`. The kernel blocks the game's
    // upload/erase call until we answer, so this must stay responsive and
    // must never wait on Dart.
    void startRumbleThread();
    void stopRumbleThread();
    void rumbleLoop();
    void drainRumbleEvents();
    void handleUpload(int requestId);
    void handleErase(int requestId);
    void handlePlayback(int effectId, int value);
    void pushRumble(const RumbleEvent& event);
    void pushStart(int effectId, const ff_effect& effect);

    int wakeFd = -1; // eventfd used to ask the thread to exit
    std::thread rumbleThread;

    // Only touched by the rumble thread.
    std::map<int, ff_effect> effects; // uploaded FF_RUMBLE effects by id
    std::set<int> playing;            // effect ids currently started

    std::mutex rumbleMutex;
    std::deque<RumbleEvent> rumbleQueue;
};
