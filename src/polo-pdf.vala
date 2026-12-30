/*
 * polo-pdf.vala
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

/* Polo PDF plugin.
 *
 * Runs the PDF actions of the Polo context menu. The GUI (PdfTask and
 * ProgressPanelPdfTask) drives this program and parses its output:
 *
 *   Input: <file>              file being processed (shown as status)
 *   Created: <file>            new file created
 *   Replaced: <file>           original file replaced in place
 *   Removed: <file>            original file deleted after a successful run
 *   Batch: <n>/<total> complete progress counter, one step per input file
 *   E: <message>               error (stderr), collected and shown by the GUI
 *
 * PDF transformations are delegated to qpdf (page operations, encryption,
 * stream regrouping) and ghostscript (resolution, colour and font based
 * re-encoding). Neither tool ever writes straight to the user's file: output
 * goes to a temporary file next to the target which is then renamed, so a
 * failed or cancelled run can never destroy the original document. */

using GLib;

using TeeJee.Logging;
using TeeJee.FileSystem;
using TeeJee.ProcessHelper;
using TeeJee.System;
using TeeJee.Misc;
using TeeJee.PoloPlugin;

public enum PdfAction {
	SPLIT,
	MERGE,
	COMPRESS,
	UNCOMPRESS,
	PROTECT,
	UNPROTECT,
	DECOLOR,
	OPTIMIZE,
	ROTATE
}

private const string HELP_TEXT =
	"Syntax: polo-pdf <command> [options] <file(s)...>\n"
	+ "\n"
	+ "Commands:\n"
	+ "  split [--inplace] <files>                        Split each document into single page files\n"
	+ "  merge [--inplace] <files>                        Merge documents into one file (sorted by name)\n"
	+ "  compress [--inplace] <files>                     Reduce file size by downscaling images\n"
	+ "  uncompress [--inplace] <files>                   Write streams and objects uncompressed\n"
	+ "  protect --pass <password> [--inplace] <files>    Encrypt the document with a password\n"
	+ "  unprotect --pass <password> [--inplace] <files>  Remove the password from a document\n"
	+ "  decolor [--inplace] <files>                      Convert the document to grayscale\n"
	+ "  optimize --target <target> [--inplace] <files>   Optimize for screen|ebook|printer|prepress|default\n"
	+ "  rotate --rotation <angle> [--inplace] <files>    Rotate pages left|right|flip\n"
	+ "\n"
	+ "Options:\n"
	+ "  --pass <password>  Password for protect/unprotect\n"
	+ "  --inplace          Replace the original file instead of creating a new one\n"
	+ "  --version          Print plugin version and exit\n"
	+ "  --help             Show this help\n";

public static int main(string[] args){

	// progress values are printed with printf and parsed with a '.' decimal
	// separator, regardless of the user's locale
	set_numeric_locale("C");

	PdfAction action = PdfAction.SPLIT;
	string command = "";
	string password = "";
	string target = "";
	string rotation = "";
	bool inplace = false;
	var files = new Gee.ArrayList<string>();

	if (args.length < 2){
		stdout.printf(HELP_TEXT);
		return 1;
	}

	for (int k = 1; k < args.length; k++){

		string arg = args[k];

		switch (arg.down()){

		case "--version":
			print_version("polo-pdf");
			return 0;

		case "--help":
		case "-h":
			stdout.printf(HELP_TEXT);
			return 0;

		case "--inplace":
			inplace = true;
			break;

		case "--pass":
			k++;
			if (k >= args.length){
				print_error("Missing value for --pass");
				return 1;
			}
			password = args[k];
			break;

		case "--target":
			k++;
			if (k >= args.length){
				print_error("Missing value for --target");
				return 1;
			}
			target = args[k].down();
			break;

		case "--rotation":
			k++;
			if (k >= args.length){
				print_error("Missing value for --rotation");
				return 1;
			}
			rotation = args[k].down();
			break;

		case "split":
		case "merge":
		case "compress":
		case "uncompress":
		case "protect":
		case "unprotect":
		case "decolor":
		case "optimize":
		case "rotate":
			if (command.length > 0){
				print_error("Multiple commands specified: %s %s".printf(command, arg));
				return 1;
			}
			command = arg.down();
			break;

		default:
			if (arg.has_prefix("-")){
				print_error("Unknown option: %s".printf(arg));
				return 1;
			}
			files.add(arg);
			break;
		}
	}

	if (command.length == 0){
		print_error("No command specified");
		stdout.printf(HELP_TEXT);
		return 1;
	}

	// validate ------------------------------------

	switch (command){
	case "split":
		action = PdfAction.SPLIT;
		break;
	case "merge":
		action = PdfAction.MERGE;
		break;
	case "compress":
		action = PdfAction.COMPRESS;
		break;
	case "uncompress":
		action = PdfAction.UNCOMPRESS;
		break;
	case "protect":
		action = PdfAction.PROTECT;
		break;
	case "unprotect":
		action = PdfAction.UNPROTECT;
		break;
	case "decolor":
		action = PdfAction.DECOLOR;
		break;
	case "optimize":
		action = PdfAction.OPTIMIZE;
		break;
	case "rotate":
		action = PdfAction.ROTATE;
		break;
	}

	if (files.size == 0){
		print_error("No files specified");
		return 1;
	}

	if (((action == PdfAction.PROTECT) || (action == PdfAction.UNPROTECT)) && (password.length == 0)){
		print_error("Password not specified");
		return 1;
	}

	if ((action == PdfAction.OPTIMIZE) && (target.length == 0)){
		print_error("Optimize target not specified");
		return 1;
	}

	if ((action == PdfAction.ROTATE)
		&& (rotation != "left") && (rotation != "right") && (rotation != "flip")){
		print_error("Invalid rotation: %s (expected left, right or flip)".printf(rotation));
		return 1;
	}

	string missing_tool = "";
	foreach (string tool in required_tools(action)){
		if (!cmd_exists(tool)){
			missing_tool = tool;
			break;
		}
	}

	if (missing_tool.length > 0){
		print_error("Missing dependency: %s".printf(missing_tool));
		return 1;
	}

	// execute -------------------------------------

	// merging is a single operation on the whole selection
	if (action == PdfAction.MERGE){
		return (merge_documents(files, inplace)) ? 0 : 1;
	}

	int total = files.size;
	int count = 0;
	bool all_ok = true;

	foreach (string file_path in files){

		print_line("Input: %s".printf(file_path));

		bool ok = process_file(action, file_path, inplace, password, target, rotation);

		if (!ok){ all_ok = false; }

		count++;
		print_line("Batch: %d/%d complete".printf(count, total));
	}

	return all_ok ? 0 : 1;
}

// tool helpers -------------------------------------------------------------

private string[] required_tools(PdfAction action){

	switch (action){
	case PdfAction.SPLIT:
	case PdfAction.MERGE:
	case PdfAction.UNCOMPRESS:
	case PdfAction.PROTECT:
	case PdfAction.UNPROTECT:
	case PdfAction.ROTATE:
		return { "qpdf" };
	default:
		return { "gs" };
	}
}

private string gs_command(){
	/* Ghostscript is packaged as 'gs' on Debian, and some distributions also
	 * ship a 'ghostscript' wrapper */
	return cmd_exists("gs") ? "gs" : "ghostscript";
}

private string qpdf_command(){
	return "qpdf";
}

// progress / output helpers ------------------------------------------------

private void report_created(string path){
	print_line("Created: %s".printf(path));
}

private void report_replaced(string path){
	print_line("Replaced: %s".printf(path));
}

private void report_removed(string path){
	print_line("Removed: %s".printf(path));
}

// paths -------------------------------------------------------------------

private string temp_sibling_path(string near_path, string extension = ".pdf"){
	string dir = file_parent(near_path);
	return path_combine(dir, ".polo-pdf-%s%s".printf(random_string(10), extension));
}

private string make_output_path(string input, string suffix, out bool exists){

	string title = file_get_title(input);
	string ext = file_get_extension(input);
	if (ext.length == 0) { ext = ".pdf"; }

	if (suffix.length > 0){
		title += "-" + suffix;
	}

	string candidate = path_combine(file_parent(input), title + ext);

	exists = file_exists(candidate);

	return file_generate_unique_name(candidate);
}

/* Moves a freshly created file over its target, preserving the mode of the
 * replaced file (qpdf/gs create 0644 files, the original may differ). */

private bool replace_file(string tmp_path, string target_path, out string error){

	error = "";

	int mode = get_file_mode(target_path);

	if (FileUtils.rename(tmp_path, target_path) != 0){
		error = "Failed to replace file: %s".printf(target_path);
		FileUtils.unlink(tmp_path);
		return false;
	}

	if (mode >= 0){
		Posix.chmod(target_path, (Posix.mode_t) mode);
	}

	return true;
}

private int get_file_mode(string path){
	try{
		var info = File.new_for_path(path).query_info("unix::mode", FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
		return (int) (info.get_attribute_uint32("unix::mode") & 0x1FF);
	}
	catch(Error e){
		return -1;
	}
}

/* First meaningful line of a tool's stderr, for the GUI error message */

private string error_from_output(string std_err, string fallback){

	if (std_err != null){
		foreach (string line in std_err.split("\n")){
			string txt = line.strip();
			if (txt.length == 0){ continue; }
			if (txt.has_prefix("Warning") || txt.has_prefix("WARNING")){ continue; }
			if (txt.has_prefix("Done.")){ continue; }
			if (txt.down().contains("please respect")){ continue; }
			return txt;
		}
	}

	return fallback;
}

/* True if the password opens the document; lets us report a wrong password
 * instead of a generic qpdf failure */

private bool check_password(string file_path, string password){

	var argv = new Gee.ArrayList<string>();
	argv.add(qpdf_command());
	argv.add("--password=%s".printf(password));
	argv.add("--show-npages");
	argv.add(file_path);

	string std_out, std_err;
	int status = run_process(argv_from(argv), out std_out, out std_err);

	return (status == 0);
}

private int show_npages(string file_path){
	return show_npages_with_password(file_path, null);
}

private int show_npages_with_password(string file_path, string? password){

	var argv = new Gee.ArrayList<string>();
	argv.add(qpdf_command());
	if ((password != null) && (password.length > 0)){
		argv.add("--password=%s".printf(password));
	}
	argv.add("--show-npages");
	argv.add(file_path);

	string std_out, std_err;
	int status = run_process(argv_from(argv), out std_out, out std_err);

	if (status != 0){ return -1; }

	foreach (string line in std_out.split("\n")){
		string txt = line.strip();
		if (txt.length == 0){ continue; }
		int pages = 0;
		if (int.try_parse(txt, out pages) && (pages > 0)){ return pages; }
	}

	return -1;
}

private int digit_count(int value){
	int digits = 1;
	while (value >= 10){
		value /= 10;
		digits++;
	}
	return digits;
}

// actions ------------------------------------------------------------------

private bool process_file(PdfAction action, string path, bool inplace,
	string password, string target, string rotation){

	if (!file_exists(path)){
		print_error("File not found", path);
		return false;
	}

	if (file_is_dir(path)){
		print_error("Not a regular file", path);
		return false;
	}

	if ((action == PdfAction.UNPROTECT) && !check_password(path, password)){
		print_error("Incorrect password", path);
		return false;
	}

	switch (action){
	case PdfAction.SPLIT:
		return split_document(path, inplace);
	case PdfAction.COMPRESS:
		return ghostscript_action(path, inplace, "compressed", { "-dPDFSETTINGS=/ebook" });
	case PdfAction.DECOLOR:
		return ghostscript_action(path, inplace, "gray",
			{ "-sColorConversionStrategy=Gray", "-dProcessColorModel=/DeviceGray" });
	case PdfAction.OPTIMIZE:
		return optimize_document(path, inplace, target);
	case PdfAction.UNCOMPRESS:
		return uncompress_document(path, inplace);
	case PdfAction.PROTECT:
		return protect_document(path, inplace, password);
	case PdfAction.UNPROTECT:
		return unprotect_document(path, inplace, password);
	case PdfAction.ROTATE:
		return rotate_document(path, inplace, rotation);
	default:
		print_error("Unsupported action", path);
		return false;
	}
}

// split --------------------------------------------------------------------

/* Splits a document into one file per page.
 *
 * qpdf writes '<name>-%d.pdf' with a page range that is not zero padded, so
 * ten pages would sort as 1, 10, 2. Files are first written to a hidden
 * folder next to the document and then renamed with padding that fits the
 * page count, keeping the pages in reading order. */

private bool split_document(string path, bool inplace){

	int pages = show_npages(path);

	string tmp_dir = path_combine(file_parent(path),
		".polo-pdf-%s".printf(random_string(10)));

	if (!dir_create(tmp_dir)){
		print_error("Failed to create temporary folder", path);
		return false;
	}

	string pattern = path_combine(tmp_dir, "page-%d.pdf");

	var argv = new Gee.ArrayList<string>();
	argv.add(qpdf_command());
	argv.add("--split-pages=1");
	argv.add(path);
	argv.add(pattern);

	string std_out, std_err;
	int status = run_process(argv_from(argv), out std_out, out std_err);

	if (status != 0){
		dir_delete(tmp_dir);
		print_error(error_from_output(std_err, "Failed to split document"), path);
		return false;
	}

	var generated = new Gee.ArrayList<string>();
	var dir = File.new_for_path(tmp_dir);

	try{
		var enumerator = dir.enumerate_children("standard::name", FileQueryInfoFlags.NONE);
		FileInfo? info;
		while ((info = enumerator.next_file()) != null){
			generated.add(path_combine(tmp_dir, info.get_name()));
		}
	}
	catch(Error e){
		dir_delete(tmp_dir);
		print_error(e.message, path);
		return false;
	}

	if (generated.size == 0){
		dir_delete(tmp_dir);
		print_error("No pages were produced", path);
		return false;
	}

	// sort by the page number qpdf appended to each file
	generated.sort((a, b) => {
		return page_number_of(a) - page_number_of(b);
	});

	if (pages <= 0){ pages = generated.size; }

	int width = digit_count(pages);
	if (width < 2){ width = 2; }

	string title = file_get_title(path);
	string out_dir = file_parent(path);

	int index = 0;
	foreach (string tmp_file in generated){

		index++;

		string candidate = path_combine(out_dir,
			"%s-%0*d.pdf".printf(title, width, index));

		string out_path = file_generate_unique_name(candidate);

		if (FileUtils.rename(tmp_file, out_path) != 0){
			print_error("Failed to move split page", tmp_file);
			continue;
		}

		report_created(out_path);
	}

	dir_delete(tmp_dir);

	if (inplace){
		if (file_delete(path)){
			report_removed(path);
		}
		else{
			print_error("Failed to remove original file", path);
			return false;
		}
	}

	return true;
}

private int page_number_of(string path){

	string name = file_get_title(file_basename(path));

	int index = name.last_index_of("-");
	if (index < 0){ return 0; }

	int number = 0;
	if (int.try_parse(name[index + 1 : name.length], out number)){ return number; }

	return 0;
}

// merge --------------------------------------------------------------------

private bool merge_documents(Gee.ArrayList<string> files, bool inplace){

	var inputs = new Gee.ArrayList<string>();

	foreach (string file_path in files){
		if (!file_exists(file_path)){
			print_error("File not found", file_path);
			return false;
		}
		inputs.add(file_path);
	}

	if (inputs.size < 2){
		print_error("Select at least two files to merge");
		return false;
	}

	// "Merge selected PDF files into one file by sorting on the file name"
	inputs.sort((a, b) => {
		return strcmp(file_basename(a).down(), file_basename(b).down());
	});

	foreach (string file_path in inputs){
		print_line("Input: %s".printf(file_path));
	}

	string first = inputs[0];

	var argv = new Gee.ArrayList<string>();
	argv.add(qpdf_command());
	argv.add("--empty");
	argv.add("--pages");
	foreach (string file_path in inputs){
		argv.add(file_path);
	}
	argv.add("--");

	string tmp_path;

	if (inplace){
		// merged document takes the place of the first file
		tmp_path = temp_sibling_path(first);
	}
	else{
		bool exists;
		tmp_path = make_output_path(first, "merged", out exists);
	}

	argv.add(tmp_path);

	string std_out, std_err;
	int status = run_process(argv_from(argv), out std_out, out std_err);

	if ((status != 0) || !file_exists(tmp_path)){
		print_error(error_from_output(std_err, "Failed to merge documents"), first);
		if (file_exists(tmp_path)){ FileUtils.unlink(tmp_path); }
		return false;
	}

	if (inplace){

		string error;
		if (!replace_file(tmp_path, first, out error)){
			print_error(error, first);
			return false;
		}
		report_replaced(first);

		// the remaining files were merged into the first one
		for (int i = 1; i < inputs.size; i++){
			if (file_delete(inputs[i])){
				report_removed(inputs[i]);
			}
		}
	}
	else{
		report_created(tmp_path);
	}

	print_line("Batch: 1/1 complete");

	return true;
}

// regular qpdf actions -----------------------------------------------------

private bool qpdf_action(string path, bool inplace, string suffix, Gee.ArrayList<string> options,
	string error_fallback){

	bool exists;
	string tmp_path = inplace ? temp_sibling_path(path) : make_output_path(path, suffix, out exists);

	var argv = new Gee.ArrayList<string>();
	argv.add(qpdf_command());
	foreach (string option in options){ argv.add(option); }
	argv.add(path);
	argv.add(tmp_path);

	string std_out, std_err;
	int status = run_process(argv_from(argv), out std_out, out std_err);

	if ((status != 0) || !file_exists(tmp_path)){
		print_error(error_from_output(std_err, error_fallback), path);
		if (file_exists(tmp_path)){ FileUtils.unlink(tmp_path); }
		return false;
	}

	return finish_action(path, tmp_path, inplace);
}

private bool uncompress_document(string path, bool inplace){

	var options = new Gee.ArrayList<string>();
	options.add("--stream-data=uncompress");
	options.add("--object-streams=disable");

	return qpdf_action(path, inplace, "uncompressed", options, "Failed to uncompress document");
}

private bool protect_document(string path, bool inplace, string password){

	if (document_is_encrypted(path)){
		print_error("File is already protected", path);
		return false;
	}

	var options = new Gee.ArrayList<string>();
	options.add("--encrypt");
	options.add("--user-password=%s".printf(password));
	options.add("--owner-password=%s".printf(password));
	options.add("--bits=256");
	options.add("--"); // permissions default to allowed for the owner

	return qpdf_action(path, inplace, "protected", options, "Failed to protect document");
}

private bool unprotect_document(string path, bool inplace, string password){

	if (!document_is_encrypted(path)){
		print_error("File is not protected", path);
		return false;
	}

	var options = new Gee.ArrayList<string>();
	options.add("--password=%s".printf(password));
	options.add("--decrypt");

	return qpdf_action(path, inplace, "unprotected", options, "Failed to remove password");
}

private bool rotate_document(string path, bool inplace, string rotation){

	string angle = "+90";

	switch (rotation){
	case "left":
		angle = "-90";
		break;
	case "right":
		angle = "+90";
		break;
	case "flip":
		angle = "180";
		break;
	}

	var options = new Gee.ArrayList<string>();
	options.add("--rotate=%s".printf(angle));

	return qpdf_action(path, inplace, "rotated", options, "Failed to rotate document");
}

private bool document_is_encrypted(string path){

	var argv = new Gee.ArrayList<string>();
	argv.add(qpdf_command());
	argv.add("--is-encrypted");
	argv.add(path);

	string std_out, std_err;
	int status = run_process(argv_from(argv), out std_out, out std_err);

	return (status == 0);
}

// ghostscript actions ------------------------------------------------------

private bool ghostscript_action(string path, bool inplace, string suffix,
	string[] settings){

	bool exists;
	string tmp_path = inplace ? temp_sibling_path(path) : make_output_path(path, suffix, out exists);

	var argv = new Gee.ArrayList<string>();
	argv.add(gs_command());
	argv.add("-q");
	argv.add("-dNOPAUSE");
	argv.add("-dBATCH");
	argv.add("-dQUIET");
	argv.add("-dSAFER");
	argv.add("-sDEVICE=pdfwrite");
	argv.add("-dDetectDuplicateImages=true");
	argv.add("-dCompressFonts=true");
	argv.add("-dSubsetFonts=true");
	foreach (string setting in settings){
		argv.add(setting);
	}
	argv.add("-sOutputFile=%s".printf(tmp_path));
	argv.add(path);

	string std_out, std_err;
	int status = run_process(argv_from(argv), out std_out, out std_err);

	if ((status != 0) || !file_exists(tmp_path) || (file_get_size(tmp_path) <= 0)){
		print_error(error_from_output(std_err, "Failed to process document"), path);
		if (file_exists(tmp_path)){ FileUtils.unlink(tmp_path); }
		return false;
	}

	return finish_action(path, tmp_path, inplace);
}

private bool optimize_document(string path, bool inplace, string target){

	string[] settings = {};

	switch (target){
	case "default":
		settings = {};
		break;
	case "screen":
	case "ebook":
	case "printer":
	case "prepress":
		settings = { "-dPDFSETTINGS=/%s".printf(target) };
		break;
	default:
		print_error("Invalid optimize target: %s".printf(target), path);
		return false;
	}

	return ghostscript_action(path, inplace, "optimized", settings);
}

// completion ---------------------------------------------------------------

/* Reports the result and, in place mode, swaps the temporary file in. The
 * size change is printed for the task log; the GUI only reads the
 * Created/Replaced/Removed lines. */

private bool finish_action(string path, string tmp_path, bool inplace){

	int64 size_before = file_get_size(path);
	int64 size_after = file_get_size(tmp_path);

	if (inplace){

		string error;
		if (!replace_file(tmp_path, path, out error)){
			print_error(error, path);
			return false;
		}

		report_replaced(path);
		log_msg("polo-pdf: %s: %s -> %s".printf(file_basename(path),
			format_file_size((uint64) size_before), format_file_size((uint64) size_after)));
	}
	else{
		report_created(tmp_path);
		log_msg("polo-pdf: %s: %s -> %s".printf(file_basename(tmp_path),
			format_file_size((uint64) size_before), format_file_size((uint64) size_after)));
	}

	return true;
}
