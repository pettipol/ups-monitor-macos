/* SPDX-License-Identifier: GPL-2.0-or-later
 * The linked HID symbols are synthetic. The include below is extracted
 * verbatim from the authenticated producer source by the replay runner.
 */
#include <errno.h>
#include <poll.h>
#include <signal.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <unistd.h>

#define main original_fake_main
#define hid_write original_fake_hid_write
#include "test_hidapi_native.c"
#undef hid_write
#undef main

#include "guarded_stop_pipe.inc"

static int ordinary_result;
static int inside_fake_write;
static int hold_write;

static int wait_for_stop(const char *marker)
{
	struct pollfd control = {STDIN_FILENO, POLLIN, 0};
	size_t length = strlen(marker);

	if (write(STDOUT_FILENO, marker, length) != (ssize_t)length) return 0;
	if (hold_write) {
		for (;;) pause();
	}
	if (poll(&control, 1, 1500) <= 0) return 0;
	return guarded_dump_stop_pipe_requested() && guarded_dump_signal == 0;
}

/* This barrier runs inside the function called by the production native
 * adapter as hid_write(), after the adapter's final pre-HID stop check. */
int hid_write(hid_device *handle, const unsigned char *src, size_t length)
{
	if (src[1] == 0xF7U) {
		fake.write_result = 64;
	} else {
		if (!wait_for_stop("inside-hid-write\n")) _Exit(3);
		inside_fake_write++;
		fake.write_result = ordinary_result;
	}
	return original_fake_hid_write(handle, src, length);
}

static int pipe_stop_requested(void *user)
{
	(void)user;
	return nut_guarded_dump_signal_requested();
}

int main(int argc, char **argv)
{
	mlink_hidapi_native_binding_t binding = {0};
	mlink_hidapi_native_config_t config = {
		SYNTHETIC_VID, SYNTHETIC_PID, pipe_stop_requested, &fake
	};
	mlink_health_snapshot_t snapshot;
	mlink_health_reason_t expected;
	mlink_first_io_transition_t first_io;
	unsigned char payload = 0x55;
	int pre_io;

	CHECK(argc == 2);
	alarm(8);
	CHECK(setup_guarded_dump_signals() == 0);
	CHECK(guarded_dump_arm_stop_pipe() == 0 && guarded_dump_stop_pipe);
	CHECK(!nut_guarded_dump_signal_requested());
	if (strcmp(argv[1], "startup-watchdog") == 0
	 || strcmp(argv[1], "progress-watchdog") == 0) {
		if (argv[1][0] == 'p')
			CHECK(write(STDOUT_FILENO, "active\n", 7) == 7);
		while (!guarded_dump_signal) sleep(1);
		return guarded_dump_signal == SIGTERM && !guarded_dump_stop_pipe_requested() ? 0 : 4;
	}
	ordinary_result = atoi(argv[1]);
	pre_io = strcmp(argv[1], "before-write") == 0;
	hold_write = strcmp(argv[1], "stuck-write") == 0;
	expected = pre_io || ordinary_result == 64 ? MLINK_HEALTH_STOP : MLINK_HEALTH_IO;
	reset_fake(1);
	CHECK(mlink_hidapi_native_create(&config, &binding) == 0);
	CHECK(mlink_shared_test_bind(binding.ops, binding.user));
	CHECK(mlink_shared_operational_begin() && microlink_usb_open());
	CHECK(mlink_shared_operational_published(0));
	if (pre_io) CHECK(wait_for_stop("before-hid-write\n"));
	CHECK(!microlink_usb_send_bytes(&payload, 1));
	CHECK(inside_fake_write == !pre_io && fake.write_calls == !pre_io);
	CHECK(guarded_dump_signal == 0 && nut_guarded_dump_signal_requested());
	CHECK(mlink_shared_operational_snapshot().reason == expected);
	first_io = mlink_shared_first_io_transition();
	if (expected == MLINK_HEALTH_IO) {
		CHECK(first_io.site == MLINK_FIRST_IO_WRITE_RESULT && first_io.counts_valid);
		CHECK(first_io.actual == ordinary_result && first_io.expected == 64);
		CHECK(first_io.last_stop_valid && first_io.last_stop == 0);
	} else {
		CHECK(first_io.site == MLINK_FIRST_IO_STOP_OBSERVED);
		CHECK(first_io.last_stop_valid && first_io.last_stop == 1);
	}
	CHECK(microlink_usb_cleanup_stop() && !microlink_usb_cleanup_stop());
	CHECK(fake.write_calls == !pre_io + 1 && fake.written[1] == 0xF7);
	microlink_usb_close();
	CHECK(fake.close_calls == 1 && mlink_shared_operational_cleanup_complete());
	snapshot = mlink_shared_operational_snapshot();
	CHECK(snapshot.phase == MLINK_HEALTH_FINISHED && snapshot.reason == expected);
	CHECK(!snapshot.cleanup_failed);
	mlink_shared_test_unbind();
	CHECK(finish(&binding) == 0);
	CHECK(fake.close_calls == 1 && fake.exit_calls == 1);
	CHECK(fputs(expected == MLINK_HEALTH_STOP ? "cancelled\n" : "guard-error\n", stdout) >= 0);
	return expected == MLINK_HEALTH_STOP ? 0 : 1;
}
