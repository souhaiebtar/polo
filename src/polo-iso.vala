/*
 * polo-iso.vala
 *
 * Copyright 2012-2026 Tony George <teejeetech@gmail.com>
 * Copyright 2026 souhaiebtar <tarhounisouhaieb@gmail.com>
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 2 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program; if not, write to the Free Software
 * Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston,
 * MA 02110-1301, USA.
 *
 *
 */

/* Polo ISO plugin.
 *
 * Writes a bootable ISO image to a USB device, the action behind
 * "Disk Image > Write to USB" in the Pocket menu. DeviceWriterTask drives this
 * program (as root, through pkexec) and parses its output:
 *
 *   <bytes> written        progress, one line per report interval
 *   Done: <bytes>          final byte count
 *   E: <message>           error (stderr), collected and shown by the GUI
 *
 * The image is copied sector by sector onto the raw device, the same method
 * used by Etcher and GNOME Disks, so the resulting pen drive boots exactly like
 * the ISO. The device is unmounted before writing and ejected afterwards.
 *
 * The copy is done in process rather than by piping dd: the destination is
 * opened once, progress is reported from the bytes actually written, the file
 * is fsynced before the device is powered off, and a short read or a device
 * error can never be mistaken for success. */

using GLib;

using TeeJee.Logging;
using TeeJee.FileSystem;
using TeeJee.ProcessHelper;
using TeeJee.System;
using TeeJee.Misc;
using TeeJee.PoloPlugin;

private const string HELP_TEXT =
	"Syntax: polo-iso write --iso <file.iso> --device <device> [--force]\n"
	+ "\n"
	+ "Commands:\n"
	+ "  write              Write an ISO image to a block device\n"
	+ "\n"
	+ "Options:\n"
	+ "  --iso <file>       ISO image to write\n"
	+ "  --device <node>    Target device (e.g. /dev/sdb)\n"
	+ "  --force            Write even if the image has no ISO9660 signature\n"
	+ "  --version          Print plugin version and exit\n"
	+ "  --help             Show this help\n";

// write buffer, a multiple of the 512 byte sector size
private const int BUFFER_SIZE = 4 * 1024 * 1024;
// progress is reported at most this often
private const int PROGRESS_INTERVAL_MS = 250;
// progress is also reported after this much data, even if the timer has not fired
private const int64 PROGRESS_INTERVAL_BYTES = 16 * 1024 * 1024;
// the ISO9660 volume descriptor lives at sector 16; search a little past it
private const int ISO_SIGNATURE_SCAN_LIMIT = 0x9000;

public static int main(string[] args){

	// progress values are printed with printf and parsed with a '.' decimal
	// separator, regardless of the user's locale
	set_numeric_locale("C");

	string command = "";
	string iso_path = "";
	string device = "";
	bool force = false;

	for (int k = 1; k < args.length; k++){

		string arg = args[k];

		switch (arg.down()){

		case "--version":
			print_version("polo-iso");
			return 0;

		case "--help":
		case "-h":
			stdout.printf(HELP_TEXT);
			return 0;

		case "--force":
			force = true;
			break;

		case "--iso":
			k++;
			if (k >= args.length){
				print_error("Missing value for --iso");
				return 1;
			}
			iso_path = args[k];
			break;

		case "--device":
			k++;
			if (k >= args.length){
				print_error("Missing value for --device");
				return 1;
			}
			device = args[k];
			break;

		case "write":
			command = arg.down();
			break;

		default:
			if (arg.has_prefix("-")){
				print_error("Unknown option: %s".printf(arg));
				return 1;
			}
			print_error("Unknown command: %s".printf(arg));
			return 1;
		}
	}

	if (command.length == 0){
		print_error("No command specified");
		stdout.printf(HELP_TEXT);
		return 1;
	}

	switch (command){
	case "write":
		return write_iso(iso_path, device, force);
	default:
		print_error("Unknown command: %s".printf(command));
		return 1;
	}
}

// validation ---------------------------------------------------------------

private bool validate(string iso_path, string device, bool force){

	if (iso_path.length == 0){
		print_error("ISO file not specified");
		return false;
	}

	if (device.length == 0){
		print_error("Device not specified");
		return false;
	}

	if (!file_exists(iso_path)){
		print_error("File not found", iso_path);
		return false;
	}

	if (!file_is_regular(iso_path)){
		print_error("Not a regular file", iso_path);
		return false;
	}

	if (file_get_size(iso_path) <= 0){
		print_error("File is empty", iso_path);
		return false;
	}

	if (!file_exists(device)){
		print_error("Device not found", device);
		return false;
	}

	// the image and the device must never be the same node, or the source
	// would be destroyed before it could be read
	if (same_file(iso_path, device)){
		print_error("Source and target are the same device", iso_path);
		return false;
	}

	if (is_block_device(device) && is_system_disk(device)){
		print_error("Refusing to write to the disk containing the running system", device);
		return false;
	}

	if (!force && !has_iso_signature(iso_path)){
		print_error("Not an ISO9660 image (use --force to write it anyway)", iso_path);
		return false;
	}

	return true;
}

/* True when both paths resolve to the same file or device */

private bool same_file(string path_a, string path_b){

	Posix.Stat a;
	Posix.Stat b;

	if (Posix.stat(path_a, out a) != 0){ return false; }
	if (Posix.stat(path_b, out b) != 0){ return false; }

	return (a.st_dev == b.st_dev) && (a.st_ino == b.st_ino);
}

private bool is_block_device(string path){

	Posix.Stat st;

	if (Posix.stat(path, out st) != 0){ return false; }

	return Posix.S_ISBLK(st.st_mode);
}

private int64 device_size(string path){
	Posix.Stat st;
	if (Posix.stat(path, out st) != 0){ return -1; }
	return (int64) st.st_size;
}

/* True if the device, or any partition on it, is mounted at a path that the
 * running system needs. A pen drive is a whole disk, so compare the disk and
 * the partitions under it rather than the exact node. */

private bool is_system_disk(string device){

	foreach (string mount_path in critical_mount_points()){
		string? source = source_for_mount_point(mount_path);
		if (source == null){ continue; }
		if (device_contains(device, source)){ return true; }
	}

	return false;
}

private string[] critical_mount_points(){
	return { "/", "/boot", "/boot/efi", "/home", "/usr", "/var" };
}

private string? source_for_mount_point(string mount_point){

	string contents;

	try{
		if (!FileUtils.get_contents("/proc/mounts", out contents)){ return null; }
	}
	catch(Error e){
		return null;
	}

	foreach (string line in contents.split("\n")){

		var fields = line.split(" ");
		if (fields.length < 2){ continue; }
		if (fields[1] != mount_point){ continue; }

		return fields[0];
	}

	return null;
}

/* True if 'candidate' is 'disk' itself or a partition on it (sdb, sdb1, ...) */

private bool device_contains(string disk, string candidate){

	if (candidate.length < disk.length){ return false; }
	if (!candidate.has_prefix(disk)){ return false; }

	string rest = candidate[disk.length : candidate.length];

	if (rest.length == 0){ return true; }

	for (int i = 0; i < rest.length; i++){
		char c = rest[i];
		if ((c < '0') || (c > '9')){ return false; }
	}

	return true;
}

/* All partitions of the given disk that must be unmounted before writing */

private Gee.ArrayList<string> mounted_partitions(string device){

	var list = new Gee.ArrayList<string>();
	string contents;

	try{
		if (!FileUtils.get_contents("/proc/mounts", out contents)){ return list; }
	}
	catch(Error e){
		return list;
	}

	foreach (string line in contents.split("\n")){

		var fields = line.split(" ");
		if (fields.length < 2){ continue; }

		string source = fields[0];

		if (device_contains(device, source) && !list.contains(source)){
			list.add(source);
		}
	}

	return list;
}

/* Reads the ISO9660 volume descriptor signature ("CD001" at sector 16) to
 * catch a wrong file being written to a device before it is overwritten */

private bool has_iso_signature(string iso_path){

	int fd = Posix.open(iso_path, Posix.O_RDONLY);

	if (fd < 0){ return false; }

	uint8[] buffer = new uint8[ISO_SIGNATURE_SCAN_LIMIT];
	ssize_t read_bytes = Posix.read(fd, buffer, buffer.length);

	Posix.close(fd);

	if (read_bytes < 0){ return false; }

	// look for the "CD001" magic in the volume descriptor area
	for (int i = 0x8001; (i + 5) <= read_bytes; i++){
		if ((buffer[i] == 'C') && (buffer[i + 1] == 'D')
			&& (buffer[i + 2] == '0') && (buffer[i + 3] == '0') && (buffer[i + 4] == '1')){
			return true;
		}
	}

	return false;
}

// writing ------------------------------------------------------------------

private int write_iso(string iso_path, string device, bool force){

	if (!validate(iso_path, device, force)){
		return 1;
	}

	// writing to a raw device requires root (the GUI runs this through pkexec)
	if (get_user_id_effective() != 0){
		print_error("Root access is required to write to a device");
		return 1;
	}

	int64 total_bytes = file_get_size(iso_path);

	if (is_block_device(device)){

		int64 capacity = device_size(device);

		if ((capacity > 0) && (total_bytes > capacity)){
			print_error("Image is larger than the device", device);
			return 1;
		}

		if (!unmount_all(device)){
			return 1;
		}
	}

	// read the image once, into a buffer sized for throughput
	int src_fd = Posix.open(iso_path, Posix.O_RDONLY);

	if (src_fd < 0){
		print_error("Failed to open image: %s".printf(get_error_text()), iso_path);
		return 1;
	}

	// O_SYNC is not used: writes are followed by a single fsync, which is both
	// faster and sufficient to flush the data before the device is ejected
	int dst_fd = Posix.open(device, Posix.O_WRONLY | Posix.O_CREAT | Posix.O_TRUNC, 0644);

	if (dst_fd < 0){
		Posix.close(src_fd);
		print_error("Failed to open device: %s".printf(get_error_text()), device);
		return 1;
	}

	int result = copy_data(src_fd, dst_fd, total_bytes, device);

	Posix.close(src_fd);
	Posix.close(dst_fd);

	if (result != 0){
		return result;
	}

	if (is_block_device(device)){
		eject_device(device);
	}

	return 0;
}

/* Reports a line the GUI can parse while the copy is running */

private void report_progress(int64 bytes_written){
	print_line("%lld written".printf(bytes_written));
}

private int copy_data(int src_fd, int dst_fd, int64 total_bytes, string device){

	uint8[] buffer = new uint8[BUFFER_SIZE];

	var timer = new GLib.Timer();
	timer.start();

	int64 bytes_written = 0;
	int64 bytes_at_last_report = 0;
	double time_at_last_report = 0;

	report_progress(0);

	while (bytes_written < total_bytes){

		ssize_t read_bytes = Posix.read(src_fd, buffer, buffer.length);

		if (read_bytes < 0){

			if (Posix.errno == Posix.EINTR){ continue; }

			print_error("Failed to read image: %s".printf(get_error_text()), device);
			return 1;
		}

		if (read_bytes == 0){
			// the file shrank while it was being copied
			break;
		}

		ssize_t offset = 0;

		while (offset < read_bytes){

			ssize_t written = write_at(dst_fd, buffer, offset, read_bytes);

			if (written < 0){
				print_error("Failed to write device: %s".printf(get_error_text()), device);
				return 1;
			}

			offset += written;
		}

		bytes_written += read_bytes;

		/* Report on whichever comes first, a byte threshold or a timer, so
		 * the progress bar moves steadily without flooding the pipe on fast
		 * devices (a 4 MiB chunk every 250 ms is a cheap rate on a slow one) */
		double now = timer.elapsed();

		if (((bytes_written - bytes_at_last_report) >= PROGRESS_INTERVAL_BYTES)
			|| ((now - time_at_last_report) >= PROGRESS_INTERVAL_MS)){

			bytes_at_last_report = bytes_written;
			time_at_last_report = now;

			report_progress(bytes_written);
		}
	}

	// make sure everything reaches the device before it is ejected
	if (Posix.fsync(dst_fd) != 0){
		print_error("Failed to flush device: %s".printf(get_error_text()), device);
		return 1;
	}

	if (bytes_written != total_bytes){
		print_error("Wrote %lld of %lld bytes".printf(bytes_written, total_bytes), device);
		return 1;
	}

	report_progress(bytes_written);
	print_line("Done: %lld".printf(bytes_written));

	return 0;
}

/* Writes length - offset bytes and retries when a signal interrupts the call
 * before any byte was transferred. Returns the number of bytes written, or -1
 * on error. */

private ssize_t write_at(int fd, uint8[] buffer, ssize_t offset, ssize_t length){

	unowned uint8* data = buffer;
	ssize_t written = 0;

	while (true){

		written = Posix.write(fd, data + offset, (size_t)(length - offset));

		if (written >= 0){ return written; }

		if (Posix.errno != Posix.EINTR){ return -1; }
	}
}

// device preparation -------------------------------------------------------

private bool unmount_all(string device){

	foreach (string partition in mounted_partitions(device)){

		log_msg("polo-iso: unmounting %s".printf(partition));

		string std_out, std_err;
		int status = run_process({ "udisksctl", "unmount", "-b", partition }, out std_out, out std_err);

		if (status != 0){
			// fall back to plain umount when udisks2 is not running (for
			// example on a live system or a minimal installation)
			status = run_process({ "umount", partition }, out std_out, out std_err);
		}

		if (status != 0){
			print_error("Failed to unmount %s".printf(partition), device);
			return false;
		}
	}

	return true;
}

/* Powers the device off so the user can remove it safely. udisks2 does the
 * unmount, sync and power-off in one step; the sysfs interface is used as a
 * fallback, matching the eject action of polo-disk. */

private void eject_device(string device){

	string std_out, std_err;

	if (cmd_exists("udisksctl")){

		int status = run_process({ "udisksctl", "power-off", "-b", device }, out std_out, out std_err);

		if (status == 0){
			log_msg("polo-iso: ejected %s".printf(device));
			return;
		}
	}

	eject_device_via_sysfs(device);
}

/* Fallback eject through sysfs, as used by the 'eject' action of polo-disk.
 * These are kernel attribute files: they must be written in place, and
 * replacing them (which a file copy or rename would attempt) fails. */

private void eject_device_via_sysfs(string device){

	string kname = file_basename(device).strip();

	string state_file = "/sys/block/%s/device/state".printf(kname);

	if (file_exists(state_file)){
		exec_sync("echo 'offline' > '%s'".printf(escape_single_quote(state_file)), null, null);
	}

	string delete_file = "/sys/block/%s/device/delete".printf(kname);

	if (file_exists(delete_file)){
		exec_sync("echo '1' > '%s'".printf(escape_single_quote(delete_file)), null, null);
	}

	log_msg("polo-iso: ejected %s".printf(device));
}

private string get_error_text(){
	return GLib.strerror(Posix.errno);
}
