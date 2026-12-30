/*
 * polo-clamav.vala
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

/* Polo ClamAV plugin.
 *
 * Runs ClamAV scans and manages the quarantine, using clamscan. The GUI
 * (ClamScanTask and ClamScanBox) drives this program and parses its output:
 *
 *   N scanned, N found, H:M:S elapsed ~ <path>   status line (one at a time)
 *   <path>: <signature> FOUND                    detected file
 *   SCAN SUMMARY ... END SUMMARY                 summary shown in a dialog
 *   E: <message>                                 error (stderr/stdout)
 *
 *   --list output, one record per quarantined file:
 *   PATH: <original path>
 *   ARCHIVE: <file inside the quarantine folder>
 *   SIGNATURE: <signature>
 *   MODIFIED: <date>
 *   QUARANTINED: <date>
 *   SIZE: <size>
 *
 * Quarantine files live under ~/.quarantine for a normal user and under
 * /quarantine when run as root (the "System" location in the GUI, entered
 * through pkexec). Each entry is a pair: <id>.quarantine holds the original
 * file contents, <id>.info holds the original path, size, mode and timestamps
 * as key=value lines. */

using GLib;
using Gee;

using TeeJee.Logging;
using TeeJee.FileSystem;
using TeeJee.ProcessHelper;
using TeeJee.System;
using TeeJee.Misc;
using TeeJee.PoloPlugin;

private const string HELP_TEXT =
	"Syntax: polo-clamav [options] [command]\n"
	+ "\n"
	+ "Commands:\n"
	+ "  --scan <paths...>            Scan files and folders (default: quick scan)\n"
	+ "  --list                       List quarantined files\n"
	+ "  --quarantine-from <file>     Move files listed in <file> to quarantine\n"
	+ "  --restore-from <file>        Restore quarantined files listed in <file>\n"
	+ "  --delete-from <file>         Delete quarantined files listed in <file>\n"
	+ "\n"
	+ "Options:\n"
	+ "  --fast-scan                  Skip archives and files larger than 5 MB\n"
	+ "  --deep-scan                  Scan archives, all sizes and PUAs\n"
	+ "  --scripted                   Machine readable output (accepted for compatibility)\n"
	+ "  --version                    Print plugin version and exit\n"
	+ "  --help                       Show this help\n";

// files larger than this are skipped by a quick scan (5 MB)
private const string FAST_MAX_FILESIZE = "5M";
// maximum archive nesting for a deep scan
private const int DEEP_MAX_RECURSION = 10;

private const string QUARANTINE_SUFFIX = ".quarantine";
private const string INFO_SUFFIX = ".info";

// action chosen on the command line
private enum ClamAction {
	NONE,
	SCAN,
	LIST,
	QUARANTINE,
	RESTORE,
	DELETE
}

public static int main(string[] args){

	set_numeric_locale("C");

	ClamAction action = ClamAction.NONE;
	string scan_mode = "fast";
	string list_file = "";
	var paths = new ArrayList<string>();

	for (int k = 1; k < args.length; k++){

		string arg = args[k];

		switch (arg.down()){

		case "--version":
			print_version("polo-clamav");
			return 0;

		case "--help":
		case "-h":
			stdout.printf(HELP_TEXT);
			return 0;

		case "--scripted":
			break;

		case "--fast-scan":
			scan_mode = "fast";
			break;

		case "--deep-scan":
			scan_mode = "deep";
			break;

		case "--scan":
			if (action != ClamAction.NONE){
				print_error("Multiple commands specified");
				return 1;
			}
			action = ClamAction.SCAN;
			break;

		case "--list":
			if (action != ClamAction.NONE){
				print_error("Multiple commands specified");
				return 1;
			}
			action = ClamAction.LIST;
			break;

		case "--quarantine-from":
		case "--restore-from":
		case "--delete-from":
			if (action != ClamAction.NONE){
				print_error("Multiple commands specified");
				return 1;
			}
			k++;
			if (k >= args.length){
				print_error("Missing value for %s".printf(arg));
				return 1;
			}
			list_file = args[k];
			if (arg.down() == "--quarantine-from"){ action = ClamAction.QUARANTINE; }
			else if (arg.down() == "--restore-from"){ action = ClamAction.RESTORE; }
			else { action = ClamAction.DELETE; }
			break;

		default:
			if (arg.has_prefix("-")){
				print_error("Unknown option: %s".printf(arg));
				return 1;
			}
			paths.add(arg);
			break;
		}
	}

	switch (action){

	case ClamAction.SCAN:
		if (paths.size == 0){
			print_error("No paths specified");
			return 1;
		}
		return scan(paths, scan_mode);

	case ClamAction.LIST:
		return list_quarantine();

	case ClamAction.QUARANTINE:
	case ClamAction.RESTORE:
	case ClamAction.DELETE:
		if (list_file.length == 0){
			print_error("File list not specified");
			return 1;
		}
		return process_list_file(action, list_file);

	default:
		print_error("No command specified");
		stdout.printf(HELP_TEXT);
		return 1;
	}
}

// quarantine location ------------------------------------------------------

/* The GUI offers two locations: "Local" (~/.quarantine, run as the user) and
 * "System" (/quarantine, run as root through pkexec). The effective user tells
 * them apart. */

private string quarantine_root(){

	if (get_user_id_effective() == 0){
		return "/quarantine";
	}

	return path_combine(Environment.get_home_dir(), ".quarantine");
}

private bool ensure_quarantine_root(string root){

	if (file_is_dir(root)){ return true; }

	if (DirUtils.create_with_parents(root, 0700) != 0){
		print_error("Failed to create quarantine folder: %s".printf(GLib.strerror(Posix.errno)), root);
		return false;
	}

	return true;
}

// scan ---------------------------------------------------------------------

private class ScanState : GLib.Object{

	public Mutex mutex = Mutex();
	public GLib.Timer timer = new GLib.Timer();

	public int64 scanned = 0;
	public int64 found = 0;
	public string current_path = "";
	public bool summary_mode = false;
	public bool summary_seen = false;
	public bool first_status_printed = false;
	public bool error_reported = false;
	public ArrayList<string> summary_lines = new ArrayList<string>();

	public double last_status_time = -1.0;

	public ScanState(){
		timer.start();
	}

	public void emit_status(bool force){

		double now = timer.elapsed();

		if (!force && first_status_printed && ((now - last_status_time) < 0.15)){
			return;
		}

		last_status_time = now;
		first_status_printed = true;

		print_line("%lld scanned, %lld found, %s elapsed ~ %s".printf(
			scanned, found, format_elapsed(now), current_path));
	}

	public void emit_found(string path, string signature){

		scanned++;
		found++;
		current_path = path;

		print_line("%s: %s FOUND".printf(path, signature));

		emit_status(true);
	}

	public void emit_ok(string path){

		scanned++;
		current_path = path;

		emit_status(false);
	}
}

private string format_elapsed(double seconds){

	int total = (int) seconds;

	return "%02d:%02d:%02d".printf(total / 3600, (total % 3600) / 60, total % 60);
}

private int scan(ArrayList<string> paths, string mode){

	if (!cmd_exists("clamscan")){
		print_error("Missing dependency: clamscan (install the 'clamav' package)");
		return 1;
	}

	var argv = new ArrayList<string>();
	argv.add("clamscan");
	argv.add("--stdout");
	argv.add("--verbose");
	argv.add("--recursive=yes");

	if (mode == "deep"){
		// scan inside archives, all files regardless of size, and PUAs
		argv.add("--scan-archive=yes");
		argv.add("--detect-pua=yes");
		argv.add("--max-filesize=0");
		argv.add("--max-scansize=0");
		argv.add("--max-files=0");
		argv.add("--max-recursion=%d".printf(DEEP_MAX_RECURSION));
	}
	else {
		// quick scan: skip archives and files larger than 5 MB
		argv.add("--scan-archive=no");
		argv.add("--max-filesize=%s".printf(FAST_MAX_FILESIZE));
	}

	// do not rescan quarantined files when a home folder is scanned
	string qroot = quarantine_root();

	if (file_is_dir(qroot) && !paths_include(paths, qroot)){
		argv.add("--exclude-dir=^%s$".printf(regex_escape_literal(qroot)));
	}

	argv.add("--");
	foreach (string path in paths){ argv.add(path); }

	var state = new ScanState();
	bool database_missing = false;

	int status = run_process_stream(argv_from(argv),
		(line, is_stderr) => {
			state.mutex.lock();
			handle_scan_stdout(state, line, ref database_missing);
			state.mutex.unlock();
		},
		(line, is_stderr) => {
			state.mutex.lock();
			handle_scan_stderr(state, line, ref database_missing);
			state.mutex.unlock();
		});

	if (database_missing){
		print_error("Virus database not found. Run 'sudo freshclam' to download it.");
		return 1;
	}

	if (status == -1){
		print_error("Scan was cancelled");
		return 1;
	}

	if (status == 2){
		// clamscan exits 2 on a fatal error (unreadable target, missing data, ...)
		if (!state.error_reported){
			print_error("Scan failed");
		}
		return 1;
	}

	// print the summary block the GUI collects between the two markers
	if (state.summary_seen){
		foreach (string summary_line in state.summary_lines){
			print_line(summary_line);
		}
		print_line("---------- END SUMMARY ----------");
	}

	// 0 = clean, 1 = threats found: both mean the scan completed
	return 0;
}

private bool paths_include(ArrayList<string> paths, string folder){

	foreach (string path in paths){
		if (path == folder){ return true; }
		if (path.has_prefix(folder + "/")){ return true; }
	}

	return false;
}

private void handle_scan_stdout(ScanState state, string line, ref bool database_missing){

	if (state.summary_mode){
		state.summary_lines.add(line);
		return;
	}

	string txt = line.strip();

	if (txt.length == 0){ return; }

	if (txt.contains("SCAN SUMMARY")){
		state.summary_mode = true;
		state.summary_seen = true;
		state.summary_lines.add(line);
		return;
	}

	// "Scanning /path/to/file"
	if (txt.has_prefix("Scanning ")){
		state.current_path = txt[9 : txt.length].strip();
		state.emit_status(false);
		return;
	}

	// "/path/to/file: SIGNAME FOUND"
	var match = regex_match("""^(.*): (.*) FOUND$""", line);
	if (match != null){
		state.emit_found(match.fetch(1), match.fetch(2).strip());
		return;
	}

	// "/path/to/file: OK"
	match = regex_match("""^(.*): OK$""", line);
	if (match != null){
		state.emit_ok(match.fetch(1));
		return;
	}

	// "/path/to/file: Access denied" and similar per-file problems
	match = regex_match("""^([^:]+): (.+)$""", line);
	if (match != null){
		string target = match.fetch(1);
		string detail = match.fetch(2).strip();

		if (target.has_prefix("/")){
			// a file that could not be read is reported, not fatal
			print_error("%s: %s".printf(target, detail));
			state.error_reported = true;
			state.emit_status(false);
			return;
		}
	}

	if (txt.has_prefix("ERROR:") || txt.contains("LibClamAV Error")){
		if (txt.contains("No supported database files found") || txt.contains("Can't open file or directory")){
			database_missing = true;
		}
		else {
			// the message is repeated in stderr; avoid printing it twice
			state.error_reported = true;
		}
	}

	// warnings ("Can't access file", ...) are not fatal; clamscan prints the
	// affected file to stderr, which is forwarded there
}

private void handle_scan_stderr(ScanState state, string line, ref bool database_missing){

	string txt = line.strip();

	if (txt.length == 0){ return; }

	if (txt.contains("No supported database files found") || txt.contains("Can't open file or directory")){
		database_missing = true;
		return;
	}

	if (txt.has_prefix("WARNING:")){
		txt = txt[8 : txt.length].strip();
	}

	if (txt.length == 0){ return; }

	// every remaining stderr line describes a file or a scan problem
	// ("/path: No such file or directory", "LibClamAV Error: ...")
	print_error(txt);
	state.error_reported = true;
}

// quarantine listing -------------------------------------------------------

private class QuarantineEntry : GLib.Object{
	public string original_path = "";
	public string archive_path = "";
	public string info_path = "";
	public string signature = "";
	public int64 modified = 0;
	public int64 quarantined = 0;
	public int64 size = 0;
	public int mode = 0644;
}

private ArrayList<QuarantineEntry> load_entries(string root){

	var entries = new ArrayList<QuarantineEntry>();

	if (!file_is_dir(root)){ return entries; }

	try{
		var folder = File.new_for_path(root);
		var enumerator = folder.enumerate_children("standard::name", FileQueryInfoFlags.NONE);
		FileInfo? info;

		while ((info = enumerator.next_file()) != null){
			string name = info.get_name();
			if (!name.has_suffix(INFO_SUFFIX)){ continue; }

			string info_path = path_combine(root, name);
			var entry = read_entry(info_path);
			if (entry != null){ entries.add(entry); }
		}
	}
	catch(Error e){
		log_error(e.message);
	}

	entries.sort((a, b) => {
		if (a.quarantined != b.quarantined){
			return (a.quarantined > b.quarantined) ? -1 : 1;
		}
		return strcmp(a.original_path, b.original_path);
	});

	return entries;
}

private QuarantineEntry? read_entry(string info_path){

	string contents;

	try{
		if (!FileUtils.get_contents(info_path, out contents)){ return null; }
	}
	catch(Error e){
		return null;
	}

	var entry = new QuarantineEntry();
	entry.info_path = info_path;

	foreach (string line in contents.split("\n")){
		if (line.length == 0){ continue; }

		int eq = line.index_of("=");
		if (eq < 0){ continue; }

		string key = line[0 : eq];
		string value = line[eq + 1 : line.length];

		switch (key){
		case "PATH":
			entry.original_path = value;
			break;
		case "SIGNATURE":
			entry.signature = value;
			break;
		case "MODIFIED":
			entry.modified = parse_int64(value);
			break;
		case "QUARANTINED":
			entry.quarantined = parse_int64(value);
			break;
		case "SIZE":
			entry.size = parse_int64(value);
			break;
		case "MODE":
			entry.mode = parse_octal(value);
			break;
		}
	}

	if (entry.original_path.length == 0){ return null; }

	string info_base = info_path;
	if (info_base.has_suffix(INFO_SUFFIX)){
		info_base = info_base[0 : info_base.length - INFO_SUFFIX.length];
	}
	entry.archive_path = info_base + QUARANTINE_SUFFIX;

	return entry;
}

private bool write_entry(QuarantineEntry entry){

	string contents = "PATH=%s\nSIGNATURE=%s\nMODIFIED=%lld\nQUARANTINED=%lld\nSIZE=%lld\nMODE=%o\n".printf(
		entry.original_path, entry.signature, entry.modified, entry.quarantined,
		entry.size, entry.mode);

	string tmp_path = entry.info_path + ".tmp";

	try{
		FileUtils.set_contents(tmp_path, contents);
	}
	catch(Error e){
		log_error(e.message);
		return false;
	}

	if (FileUtils.rename(tmp_path, entry.info_path) != 0){
		FileUtils.unlink(tmp_path);
		return false;
	}

	return true;
}

private int list_quarantine(){

	string root = quarantine_root();

	foreach (var entry in load_entries(root)){

		print_line("PATH: %s".printf(entry.original_path));
		print_line("ARCHIVE: %s".printf(entry.archive_path));
		print_line("SIGNATURE: %s".printf(entry.signature));
		print_line("MODIFIED: %s".printf(format_date(entry.modified)));
		print_line("QUARANTINED: %s".printf(format_date(entry.quarantined)));
		print_line("SIZE: %s".printf(format_size(entry.size)));
	}

	return 0;
}

private string format_date(int64 unix_time){

	if (unix_time <= 0){ return ""; }

	return new DateTime.from_unix_local(unix_time).format("%Y-%m-%d %H:%M:%S");
}

private string format_size(int64 bytes){

	if (bytes <= 0){ return "0 B"; }
	if (bytes < 1000){ return "%lld B".printf(bytes); }
	if (bytes < 1000LL * 1000){
		return "%.1f KB".printf(bytes / 1000.0);
	}
	if (bytes < 1000LL * 1000 * 1000){
		return "%.1f MB".printf(bytes / (1000.0 * 1000.0));
	}

	return "%.1f GB".printf(bytes / (1000.0 * 1000.0 * 1000.0));
}

// quarantine actions -------------------------------------------------------

private ArrayList<string> read_list_file(string list_file){

	var paths = new ArrayList<string>();
	string contents;

	try{
		if (!FileUtils.get_contents(list_file, out contents)){
			print_error("Failed to read file list", list_file);
			return paths;
		}
	}
	catch(Error e){
		print_error(e.message, list_file);
		return paths;
	}

	foreach (string line in contents.split("\n")){
		string path = line.strip();
		if (path.length > 0){ paths.add(path); }
	}

	return paths;
}

private int process_list_file(ClamAction action, string list_file){

	var paths = read_list_file(list_file);

	if ((paths.size == 0) && (action == ClamAction.QUARANTINE)){
		return 0;
	}

	string root = quarantine_root();

	if ((action == ClamAction.QUARANTINE) && !ensure_quarantine_root(root)){
		return 1;
	}

	int failures = 0;

	foreach (string path in paths){

		bool ok = false;

		switch (action){
		case ClamAction.QUARANTINE:
			ok = quarantine_file(root, path);
			break;
		case ClamAction.RESTORE:
			ok = restore_file(root, path);
			break;
		case ClamAction.DELETE:
			ok = delete_file(root, path);
			break;
		default:
			break;
		}

		if (!ok){ failures++; }
	}

	return (failures > 0) ? 1 : 0;
}

private bool quarantine_file(string root, string path){

	if (!file_exists(path)){ return true; } // already gone; nothing to move

	if (file_is_dir(path)){
		print_error("Not a regular file", path);
		return false;
	}

	Posix.Stat st;

	if (Posix.lstat(path, out st) != 0){
		print_error("Failed to read file: %s".printf(GLib.strerror(Posix.errno)), path);
		return false;
	}

	string id = "%s-%s".printf(timestamp_numeric(), random_string(8));

	var entry = new QuarantineEntry();
	entry.original_path = path;
	entry.signature = "";
	entry.modified = (int64) st.st_mtime;
	entry.quarantined = (int64) time_t();
	entry.size = (int64) st.st_size;
	entry.mode = (int) (st.st_mode & 0777);
	entry.archive_path = path_combine(root, id + QUARANTINE_SUFFIX);
	entry.info_path = path_combine(root, id + INFO_SUFFIX);

	if (!move_file(path, entry.archive_path)){
		print_error("Failed to move file to quarantine: %s".printf(GLib.strerror(Posix.errno)), path);
		return false;
	}

	if (!write_entry(entry)){
		// do not leave an orphaned file in quarantine
		move_file(entry.archive_path, path);
		print_error("Failed to quarantine file", path);
		return false;
	}

	return true;
}

private bool restore_file(string root, string path){

	var entry = find_entry(root, path);

	if (entry == null){
		print_error("Not in quarantine", path);
		return false;
	}

	if (!file_exists(entry.archive_path)){
		print_error("Quarantined file is missing", path);
		return false;
	}

	string parent = file_parent(path);
	if ((parent.length > 0) && !file_is_dir(parent)){
		if (DirUtils.create_with_parents(parent, 0755) != 0){
			print_error("Failed to create folder: %s".printf(GLib.strerror(Posix.errno)), parent);
			return false;
		}
	}

	if (!move_file(entry.archive_path, path)){
		print_error("Failed to restore file: %s".printf(GLib.strerror(Posix.errno)), path);
		return false;
	}

	Posix.chmod(path, (Posix.mode_t) entry.mode);
	restore_mtime(path, entry.modified);
	FileUtils.unlink(entry.info_path);

	return true;
}

private bool delete_file(string root, string path){

	var entry = find_entry(root, path);

	if (entry == null){
		print_error("Not in quarantine", path);
		return false;
	}

	bool ok = true;

	if (file_exists(entry.archive_path)){
		if (FileUtils.unlink(entry.archive_path) != 0){
			print_error("Failed to delete file: %s".printf(GLib.strerror(Posix.errno)), entry.archive_path);
			ok = false;
		}
	}

	if (file_exists(entry.info_path)){
		FileUtils.unlink(entry.info_path);
	}

	return ok;
}

private QuarantineEntry? find_entry(string root, string original_path){

	foreach (var entry in load_entries(root)){
		if (entry.original_path == original_path){
			return entry;
		}
	}

	return null;
}

/* Moves src to dst, replacing dst if it exists. rename() is used when both
 * are on the same filesystem, otherwise the file is copied and the source
 * removed; on failure the source is left untouched. */

private bool move_file(string src, string dst){

	if (FileUtils.rename(src, dst) == 0){ return true; }

	if (Posix.errno != Posix.EXDEV){
		return false;
	}

	if (!file_copy(src, dst, true)){ return false; }

	if (FileUtils.unlink(src) != 0){
		FileUtils.unlink(dst);
		return false;
	}

	return true;
}

private void restore_mtime(string path, int64 modified){

	if (modified <= 0){ return; }

	Posix.timespec[] times = new Posix.timespec[2];
	times[0].tv_sec = (time_t) modified;
	times[0].tv_nsec = 0;
	times[1].tv_sec = (time_t) modified;
	times[1].tv_nsec = 0;

	// -100 is AT_FDCWD: operate on a path relative to the working directory
	Posix.utimensat(-100, path, times, 0);
}

// helpers ------------------------------------------------------------------

/* File modes are stored in octal ("644", as written with %o) */

private int parse_octal(string text){

	if ((text == null) || (text.strip().length == 0)){ return 0644; }

	string s = text.strip();
	int value = 0;

	for (int i = 0; i < s.length; i++){
		char c = s[i];
		if ((c < '0') || (c > '7')){ return 0644; }
		value = value * 8 + (int)(c - '0');
	}

	return value;
}

private int64 parse_int64(string text){

	if ((text == null) || (text.strip().length == 0)){ return 0; }

	int64 value = 0;
	if (int64.try_parse(text.strip(), out value)){ return value; }
	return 0;
}

/* Escapes the characters that have a meaning in the regular expressions
 * accepted by clamscan's --exclude / --exclude-dir options */

private string regex_escape_literal(string txt){

	var sb = new StringBuilder();

	for (int i = 0; i < txt.length; i++){
		char c = txt[i];
		string s = c.to_string();
		if ("\\.^$*+?()[]{}|".contains(s)){
			sb.append_c('\\');
		}
		sb.append_c(c);
	}

	return sb.str;
}
