#include "Gamepad.h"
#include <cerrno>
#include <cstring>
#include <fcntl.h>
#include <linux/input-event-codes.h>
#include <linux/uinput.h>
#include <poll.h>
#include <sys/eventfd.h>
#include <sys/ioctl.h>
#include <unistd.h>

// How many effects the kernel may hold for this device at once.
static const int FF_EFFECTS_MAX = 16;

// Rumble events waiting for Dart to collect them. If Dart stops polling, this
// is the bound: on overflow we drop everything and queue a stop-all, so a
// stuck consumer can only ever result in silence, never in stale vibration.
static const size_t RUMBLE_QUEUE_MAX = 256;

Gamepad::Gamepad() {
  // O_RDWR: force feedback requests come back to us on this same fd.
  fd = open("/dev/uinput", O_RDWR | O_NONBLOCK);
  if (fd < 0) {
    perror("open");
    exit(1);
  }

  keyMap = {{"A", BTN_A},
            {"B", BTN_B},
            {"X", BTN_X},
            {"Y", BTN_Y},
            {"UP", BTN_DPAD_UP},
            {"DOWN", BTN_DPAD_DOWN},
            {"LEFT", BTN_DPAD_LEFT},
            {"RIGHT", BTN_DPAD_RIGHT},
            {"LB", BTN_TL},
            {"RB", BTN_TR},
            {"START", BTN_START},
            {"SELECT", BTN_SELECT},
            {"LS", BTN_THUMBL},
            {"RS", BTN_THUMBR},
            {"GUIDE", BTN_MODE}};

  enableGamepad();

  uinput_setup usetup{};
  usetup.id.bustype = BUS_USB;

  usetup.id.vendor = 0x045e;  // Microsoft
  usetup.id.product = 0x028e; // Xbox 360 Controller
  strncpy(usetup.name, "Gamypad", UINPUT_MAX_NAME_SIZE);
  // Non-zero, or the kernel refuses to accept any force-feedback effects.
  usetup.ff_effects_max = FF_EFFECTS_MAX;

  ioctl(fd, UI_DEV_SETUP, &usetup);
  ioctl(fd, UI_DEV_CREATE);
  sleep(1);

  // After UI_DEV_CREATE a game can upload effects at any moment.
  startRumbleThread();
}

Gamepad::~Gamepad() {
  // Stop answering uploads before the device goes away.
  stopRumbleThread();
  ioctl(fd, UI_DEV_DESTROY);
  close(fd);
}

void Gamepad::enableGamepad() {
  const int RANGE_NUM = 32767;
  const int ABS_FLAT = 128;
  const int ABS_FUZZ = 16;
  const int ABS_VALUE = 0;

  ioctl(fd, UI_SET_EVBIT, EV_KEY);
  ioctl(fd, UI_SET_EVBIT, EV_SYN);
  ioctl(fd, UI_SET_EVBIT, EV_ABS);

  // Force feedback: the pad advertises rumble only.
  ioctl(fd, UI_SET_EVBIT, EV_FF);
  ioctl(fd, UI_SET_FFBIT, FF_RUMBLE);

  ioctl(fd, UI_SET_ABSBIT, ABS_X);
  ioctl(fd, UI_SET_ABSBIT, ABS_Y);
  ioctl(fd, UI_SET_ABSBIT, ABS_RX);
  ioctl(fd, UI_SET_ABSBIT, ABS_RY);
  ioctl(fd, UI_SET_ABSBIT, ABS_Z);
  ioctl(fd, UI_SET_ABSBIT, ABS_RZ);

  for (auto const &[name, code] : keyMap) {
    ioctl(fd, UI_SET_KEYBIT, code);
  }

  // Left stick X
  uinput_abs_setup abs_x{};
  abs_x.code = ABS_X;
  abs_x.absinfo.maximum = RANGE_NUM;
  abs_x.absinfo.minimum = -RANGE_NUM;
  abs_x.absinfo.flat = ABS_FLAT;
  abs_x.absinfo.fuzz = ABS_FUZZ;
  abs_x.absinfo.value = ABS_VALUE;
  ioctl(fd, UI_ABS_SETUP, &abs_x);

  // Left Stick Y
  uinput_abs_setup abs_y{};
  abs_y.code = ABS_Y;
  abs_y.absinfo.maximum = RANGE_NUM;
  abs_y.absinfo.minimum = -RANGE_NUM;
  abs_y.absinfo.flat = ABS_FLAT;
  abs_y.absinfo.fuzz = ABS_FUZZ;
  abs_y.absinfo.value = ABS_VALUE;
  ioctl(fd, UI_ABS_SETUP, &abs_y);

  // Right Stick X
  uinput_abs_setup abs_rx{};
  abs_rx.code = ABS_RX;
  abs_rx.absinfo.maximum = RANGE_NUM;
  abs_rx.absinfo.minimum = -RANGE_NUM;
  abs_rx.absinfo.flat = ABS_FLAT;
  abs_rx.absinfo.fuzz = ABS_FUZZ;
  abs_rx.absinfo.value = ABS_VALUE;
  ioctl(fd, UI_ABS_SETUP, &abs_rx);

  // Right Stick Y
  uinput_abs_setup abs_ry{};
  abs_ry.code = ABS_RY;
  abs_ry.absinfo.maximum = RANGE_NUM;
  abs_ry.absinfo.minimum = -RANGE_NUM;
  abs_ry.absinfo.flat = ABS_FLAT;
  abs_ry.absinfo.fuzz = ABS_FUZZ;
  abs_ry.absinfo.value = ABS_VALUE;
  ioctl(fd, UI_ABS_SETUP, &abs_ry);

  // Left Trigger (ABS_Z)
  uinput_abs_setup abs_z{};
  abs_z.code = ABS_Z;
  abs_z.absinfo.minimum = 0;
  abs_z.absinfo.maximum = 255;
  abs_z.absinfo.flat = 0;
  abs_z.absinfo.fuzz = 0;
  abs_z.absinfo.value = 0;
  ioctl(fd, UI_ABS_SETUP, &abs_z);

  // Right Trigger (ABS_RZ)
  uinput_abs_setup abs_rz{};
  abs_rz.code = ABS_RZ;
  abs_rz.absinfo.minimum = 0;
  abs_rz.absinfo.maximum = 255;
  abs_rz.absinfo.flat = 0;
  abs_rz.absinfo.fuzz = 0;
  abs_rz.absinfo.value = 0;
  ioctl(fd, UI_ABS_SETUP, &abs_rz);

  // D-pad horizontal (X) and vertical (Y)
  ioctl(fd, UI_SET_ABSBIT, ABS_HAT0X);
  ioctl(fd, UI_SET_ABSBIT, ABS_HAT0Y);

  uinput_abs_setup abs_hatx{};
  abs_hatx.code = ABS_HAT0X;
  abs_hatx.absinfo.minimum = -1;
  abs_hatx.absinfo.maximum = 1;
  abs_hatx.absinfo.flat = 0;
  abs_hatx.absinfo.fuzz = 0;
  abs_hatx.absinfo.value = 0;
  ioctl(fd, UI_ABS_SETUP, &abs_hatx);

  uinput_abs_setup abs_haty{};
  abs_haty.code = ABS_HAT0Y;
  abs_haty.absinfo.minimum = -1;
  abs_haty.absinfo.maximum = 1;
  abs_haty.absinfo.flat = 0;
  abs_haty.absinfo.fuzz = 0;
  abs_haty.absinfo.value = 0;
  ioctl(fd, UI_ABS_SETUP, &abs_haty);
}

void Gamepad::emit(int type, int code, int value) {
  input_event ie{};
  memset(&ie, 0, sizeof(ie));
  ie.type = type;
  ie.code = code;
  ie.value = value;
  gettimeofday(&ie.time, nullptr);
  write(fd, &ie, sizeof(ie));
}

void Gamepad::pressKey(const std::string &key) {
  emit(EV_KEY, keyMap[key], 1);
  emit(EV_SYN, SYN_REPORT, 0);
}

void Gamepad::releaseKey(const std::string &key) {
  emit(EV_KEY, keyMap[key], 0);
  emit(EV_SYN, SYN_REPORT, 0);
}

// Type = 1 -> right stick or 0 = left stick. X and Y are axes
void Gamepad::setAxis(int type, int valueX, int valueY) {
  if (type == 0) { // left stick
    emit(EV_ABS, ABS_X, valueX);
    emit(EV_ABS, ABS_Y, valueY);
  } else { // right stick
    emit(EV_ABS, ABS_RX, valueX);
    emit(EV_ABS, ABS_RY, valueY);
  }
  emit(EV_SYN, SYN_REPORT, 0); // flush events
}

// xValue: -1 = LEFT, 0 = neutral, 1 = RIGHT
// yValue: -1 = UP, 0 = neutral, 1 = DOWN
void Gamepad::setDpad(int xValue, int yValue) {
  emit(EV_ABS, ABS_HAT0X, xValue);
  emit(EV_ABS, ABS_HAT0Y, yValue);
  emit(EV_SYN, SYN_REPORT, 0);
}

void Gamepad::setTrigger(int type, int value) {
  int code = type == 0 ? ABS_Z : ABS_RZ;
  emit(EV_ABS, code, value);
  emit(EV_SYN, SYN_REPORT, 0);
}

// ---------------------------------------------------------------------------
// Force feedback (rumble)
// ---------------------------------------------------------------------------

void Gamepad::startRumbleThread() {
  wakeFd = eventfd(0, EFD_NONBLOCK | EFD_CLOEXEC);
  if (wakeFd < 0) {
    perror("eventfd");
    return; // input still works; rumble just stays silent
  }
  rumbleThread = std::thread([this] { rumbleLoop(); });
}

void Gamepad::stopRumbleThread() {
  if (wakeFd >= 0) {
    uint64_t one = 1;
    ssize_t ignored = write(wakeFd, &one, sizeof(one));
    (void)ignored;
  }
  if (rumbleThread.joinable()) rumbleThread.join();
  if (wakeFd >= 0) {
    close(wakeFd);
    wakeFd = -1;
  }
}

void Gamepad::rumbleLoop() {
  struct pollfd fds[2];
  fds[0] = {fd, POLLIN, 0};
  fds[1] = {wakeFd, POLLIN, 0};

  while (true) {
    int ready = poll(fds, 2, -1);
    if (ready < 0) {
      if (errno == EINTR) continue;
      break;
    }
    if (fds[1].revents & POLLIN) break; // asked to exit
    if (fds[0].revents & POLLIN) drainRumbleEvents();
    if (fds[0].revents & (POLLERR | POLLHUP | POLLNVAL)) break;
  }
}

void Gamepad::drainRumbleEvents() {
  struct input_event ie;
  while (true) {
    ssize_t n = read(fd, &ie, sizeof(ie));
    if (n != (ssize_t)sizeof(ie)) break; // EAGAIN: drained

    if (ie.type == EV_UINPUT) {
      if (ie.code == UI_FF_UPLOAD) handleUpload(ie.value);
      else if (ie.code == UI_FF_ERASE) handleErase(ie.value);
    } else if (ie.type == EV_FF) {
      handlePlayback(ie.code, ie.value);
    }
  }
}

// A game uploaded (or replaced) an effect. The kernel keeps the game's call
// blocked until UI_END_FF_UPLOAD, so always finish the handshake.
void Gamepad::handleUpload(int requestId) {
  struct uinput_ff_upload upload;
  memset(&upload, 0, sizeof(upload));
  upload.request_id = requestId;
  if (ioctl(fd, UI_BEGIN_FF_UPLOAD, &upload) < 0) return;

  const int id = upload.effect.id;
  if (upload.effect.type == FF_RUMBLE) {
    effects[id] = upload.effect;
    upload.retval = 0;
    // Replacing an effect that is playing changes it in place.
    if (playing.count(id)) pushStart(id, upload.effect);
  } else {
    upload.retval = -EINVAL; // only rumble is advertised
  }

  ioctl(fd, UI_END_FF_UPLOAD, &upload);
}

// A game erased an effect (or the kernel is freeing it on close).
void Gamepad::handleErase(int requestId) {
  struct uinput_ff_erase erase;
  memset(&erase, 0, sizeof(erase));
  erase.request_id = requestId;
  if (ioctl(fd, UI_BEGIN_FF_ERASE, &erase) < 0) return;

  const int id = (int)erase.effect_id;
  effects.erase(id);
  playing.erase(id);
  pushRumble({RUMBLE_REMOVE, id, 0, 0, 0, 0});

  erase.retval = 0;
  ioctl(fd, UI_END_FF_ERASE, &erase);
}

// value > 0: start (the number is a repeat count, which we do not honour: one
// play is one `durationMs`). value == 0: stop.
void Gamepad::handlePlayback(int effectId, int value) {
  if (value > 0) {
    auto it = effects.find(effectId);
    if (it == effects.end()) return; // never uploaded, nothing to play
    playing.insert(effectId);
    pushStart(effectId, it->second);
  } else {
    playing.erase(effectId);
    pushRumble({RUMBLE_STOP, effectId, 0, 0, 0, 0});
  }
}

void Gamepad::pushStart(int effectId, const ff_effect& effect) {
  pushRumble({RUMBLE_START, effectId, (int32_t)effect.u.rumble.strong_magnitude,
              (int32_t)effect.u.rumble.weak_magnitude,
              (int32_t)effect.replay.length, (int32_t)effect.replay.delay});
}

void Gamepad::pushRumble(const RumbleEvent& event) {
  std::lock_guard<std::mutex> lock(rumbleMutex);
  if (rumbleQueue.size() >= RUMBLE_QUEUE_MAX) {
    rumbleQueue.clear();
    rumbleQueue.push_back({RUMBLE_STOP_ALL, -1, 0, 0, 0, 0});
  }
  rumbleQueue.push_back(event);
}

bool Gamepad::pollRumble(RumbleEvent* out) {
  std::lock_guard<std::mutex> lock(rumbleMutex);
  if (rumbleQueue.empty()) return false;
  *out = rumbleQueue.front();
  rumbleQueue.pop_front();
  return true;
}
