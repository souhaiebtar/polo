/*
 * polo-image.vala
 *
 * Copyright 2017 Tony George <teejeetech@gmail.com>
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

using GLib;
using Gdk;

using TeeJee.Logging;
using TeeJee.FileSystem;
using TeeJee.ProcessHelper;
using TeeJee.System;
using TeeJee.Misc;

public const int PLUGIN_VERSION = 18080;

public enum ImageActionType {
	OPTIMIZE_PNG,
	REDUCE_JPEG,
	DECOLOR,
	BOOST_COLOR,
	REDUCE_COLOR,
	RESIZE,
	ROTATE,
	CONVERT,
	SET_WALLPAPER
}

public static int main(string[] args) {

	string help_text =
		"Syntax: polo-image <command> [options] <file(s)...>\n"
		+ "\n"
		+ "Commands:\n"
		+ "  optimize-png [--inplace] <files>                 Optimize PNG files losslessly (requires pngcrush)\n"
		+ "  reduce-jpeg [--quality N] [--inplace] <files>    Re-encode JPEG files at lower quality (default 90)\n"
		+ "  decolor [--inplace] <files>                      Convert images to grayscale\n"
		+ "  boost-color [--level light|medium|strong] [--inplace] <files>   Increase saturation\n"
		+ "  reduce-color [--level light|medium|strong] [--inplace] <files>  Decrease saturation\n"
		+ "  resize [--width W] [--height H] [--inplace] <files>             Downscale preserving aspect ratio\n"
		+ "  rotate --rotation left|right|flip [--inplace] <files>           Rotate or flip images\n"
		+ "  convert --format png|jpeg|tiff|bmp|ico [--quality N] [--inplace] <files>\n"
		+ "  set-wallpaper <file>                             Set image as desktop wallpaper\n"
		+ "\n"
		+ "Options:\n"
		+ "  --inplace          Replace the original file instead of creating a new one\n"
		+ "  --version          Print plugin version and exit\n"
		+ "  --help             Show this help\n";

	if (args.length < 2) {
		stdout.printf(help_text);
		return 1;
	}

	string command = "";
	bool inplace = false;
	int width = 0;
	int height = 0;
	int quality = 90;
	string format = "";
	string level = "medium";
	string rotation = "";
	var files = new Gee.ArrayList<string>();

	for (int k = 1; k < args.length; k++) {

		string arg = args[k];
		switch (arg.down()) {

		case "--version":
			stdout.printf("polo-image:%d\n", PLUGIN_VERSION);
			return 0;

		case "--help":
		case "-h":
			stdout.printf(help_text);
			return 0;

		case "--inplace":
			inplace = true;
			break;

		case "--width":
			k++;
			if (k >= args.length) {
				stderr.printf("E: Missing value for --width\n");
				return 1;
			}
			if (!int.try_parse(args[k], out width) || (width < 0)) {
				stderr.printf("E: Invalid width: %s\n", args[k]);
				return 1;
			}
			break;

		case "--height":
			k++;
			if (k >= args.length) {
				stderr.printf("E: Missing value for --height\n");
				return 1;
			}
			if (!int.try_parse(args[k], out height) || (height < 0)) {
				stderr.printf("E: Invalid height: %s\n", args[k]);
				return 1;
			}
			break;

		case "--quality":
			k++;
			if (k >= args.length) {
				stderr.printf("E: Missing value for --quality\n");
				return 1;
			}
			if (!int.try_parse(args[k], out quality) || (quality < 1) || (quality > 100)) {
				stderr.printf("E: Invalid quality: %s\n", args[k]);
				return 1;
			}
			break;

		case "--format":
			k++;
			if (k >= args.length) {
				stderr.printf("E: Missing value for --format\n");
				return 1;
			}
			format = args[k].down();
			break;

		case "--level":
			k++;
			if (k >= args.length) {
				stderr.printf("E: Missing value for --level\n");
				return 1;
			}
			level = args[k].down();
			break;

		case "--rotation":
			k++;
			if (k >= args.length) {
				stderr.printf("E: Missing value for --rotation\n");
				return 1;
			}
			rotation = args[k].down();
			break;

		case "optimize-png":
		case "reduce-jpeg":
		case "decolor":
		case "boost-color":
		case "reduce-color":
		case "resize":
		case "rotate":
		case "convert":
		case "set-wallpaper":
			if (command.length > 0) {
				stderr.printf("E: Multiple commands specified: %s %s\n", command, arg);
				return 1;
			}
			command = arg.down();
			break;

		default:
			if (arg.has_prefix("-")) {
				stderr.printf("E: Unknown option: %s\n", arg);
				return 1;
			}
			files.add(arg);
			break;
		}
	}

	if (command.length == 0) {
		stderr.printf("E: No command specified\n");
		stdout.printf(help_text);
		return 1;
	}

	if (command == "set-wallpaper") {
		if (files.size == 0) {
			stderr.printf("E: No image file specified\n");
			return 1;
		}
		string err = "";
		if (!set_wallpaper(files[0], out err)) {
			stderr.printf("E: %s\n", err);
			return 1;
		}
		stdout.printf("Wallpaper set: %s\n", files[0]);
		return 0;
	}

	if (files.size == 0) {
		stderr.printf("E: No files specified\n");
		return 1;
	}

	ImageActionType action;
	switch (command) {
	case "optimize-png":
		action = ImageActionType.OPTIMIZE_PNG;
		break;
	case "reduce-jpeg":
		action = ImageActionType.REDUCE_JPEG;
		break;
	case "decolor":
		action = ImageActionType.DECOLOR;
		break;
	case "boost-color":
		action = ImageActionType.BOOST_COLOR;
		break;
	case "reduce-color":
		action = ImageActionType.REDUCE_COLOR;
		break;
	case "resize":
		action = ImageActionType.RESIZE;
		break;
	case "rotate":
		action = ImageActionType.ROTATE;
		break;
	case "convert":
		action = ImageActionType.CONVERT;
		break;
	default:
		stderr.printf("E: Unknown command: %s\n", command);
		return 1;
	}

	int total = files.size;
	int count = 0;
	bool all_ok = true;
	bool is_convert = (action == ImageActionType.CONVERT);

	foreach (string file_path in files) {

		stdout.printf("Input: %s\n", file_path);
		stdout.flush();

		string outpath = "";
		string error = "";

		bool ok = process_file(action, file_path, inplace, width, height, quality, format, level, rotation,
			out outpath, out error);

		if (ok) {
			if (inplace) {
				if (is_convert && (outpath != file_path)) {
					stdout.printf("Removed: %s\n", file_path);
					stdout.printf("Created: %s\n", outpath);
				}
				else {
					stdout.printf("Replaced: %s\n", outpath);
				}
			}
			else {
				stdout.printf("Created: %s\n", outpath);
			}
		}
		else {
			all_ok = false;
			stderr.printf("E: %s: %s\n", file_path, error);
		}

		stdout.flush();
		stderr.flush();

		count++;
		stdout.printf("Batch: %d/%d complete\n", count, total);
		stdout.flush();
	}

	return all_ok ? 0 : 1;
}

// action processing -----------------------------------------------------------------

private bool process_file(ImageActionType action, string path, bool inplace,
	int width, int height, int quality, string target_format, string level, string rotation,
	out string output_path, out string error) {

	output_path = path;
	error = "";

	if (!file_exists(path)) {
		error = "File not found";
		return false;
	}

	if (file_is_dir(path)) {
		error = "Not a regular file";
		return false;
	}

	string message = "";
	Gdk.Pixbuf? pixbuf = null;

	if (action == ImageActionType.OPTIMIZE_PNG) {
		return process_optimize_png(path, inplace, out output_path, out error);
	}

	if (action == ImageActionType.RESIZE) {
		if ((width <= 0) && (height <= 0)) {
			error = "No target width or height specified";
			return false;
		}
	}

	pixbuf = load_image(path, out message);
	if (pixbuf == null) {
		error = (message.length > 0) ? message : "Failed to load image";
		return false;
	}

	string source_format = image_format_from_file(path);
	if (source_format.length == 0) {
		error = "Unsupported image format";
		return false;
	}
	string source_ext = file_get_extension(path).down();

	string out_format = source_format;
	string out_ext = source_ext;
	string suffix = "";
	string target = path;
	bool overwrite = inplace;
	bool delete_source_after = false;

	switch (action) {

	case ImageActionType.REDUCE_JPEG:
		if (!is_jpeg_path(path)) {
			error = "Not a JPEG image";
			return false;
		}
		out_format = "jpeg";
		suffix = "reduced";
		break;

	case ImageActionType.DECOLOR:
		pixbuf = apply_saturation(pixbuf, 0.0f, out message);
		if (pixbuf == null) { error = message; return false; }
		suffix = "gray";
		break;

	case ImageActionType.BOOST_COLOR: {
		double sat;
		if (!resolve_level(level, true, out sat, out message)) { error = message; return false; }
		pixbuf = apply_saturation(pixbuf, (float) sat, out message);
		if (pixbuf == null) { error = message; return false; }
		suffix = "boosted";
		break;
	}

	case ImageActionType.REDUCE_COLOR: {
		double sat;
		if (!resolve_level(level, false, out sat, out message)) { error = message; return false; }
		pixbuf = apply_saturation(pixbuf, (float) sat, out message);
		if (pixbuf == null) { error = message; return false; }
		suffix = "reduced-color";
		break;
	}

	case ImageActionType.RESIZE: {
		Gdk.Pixbuf? scaled = resize_pixbuf(pixbuf, width, height, out message);
		if (scaled == null) {
			if (message.length > 0) { error = message; return false; }
			// Smaller than target: do not upscale.
			if (inplace) {
				output_path = path;
				return true;
			}
			target = make_output_path(path, "resized", source_ext);
			if (!file_copy(path, target, true)) {
				error = "Failed to create output file";
				return false;
			}
			output_path = target;
			return true;
		}
		pixbuf = scaled;
		suffix = "resized";
		break;
	}

	case ImageActionType.ROTATE: {
		Gdk.Pixbuf? rotated = rotate_pixbuf(pixbuf, rotation, out message);
		if (rotated == null) { error = message; return false; }
		pixbuf = rotated;
		suffix = "rotated";
		break;
	}

	case ImageActionType.CONVERT: {
		string norm = normalize_format(target_format);
		if (norm.length == 0) {
			error = "Unsupported target format: %s".printf(target_format);
			return false;
		}
		out_format = norm;
		out_ext = extension_for_format(norm);
		suffix = "";
		string title = file_get_title(path);
		string dir = file_parent(path);
		string candidate = path_combine(dir, title + out_ext);
		if (inplace) {
			if (candidate == path) {
				target = path;
				overwrite = true;
			}
			else {
				target = file_generate_unique_name(candidate);
				if (target == candidate) {
					// avoid overwriting an existing file of the target name; savev
					// with overwrite=false and temp file swap only when safe
					overwrite = false;
				}
				delete_source_after = true;
			}
		}
		else {
			target = file_generate_unique_name(candidate);
			overwrite = false;
		}
		break;
	}

	default:
		break;
	}

	if (action != ImageActionType.CONVERT) {
		if (inplace) {
			target = path;
			overwrite = true;
		}
		else if (suffix.length > 0) {
			target = make_output_path(path, suffix, source_ext);
			overwrite = false;
		}
		else {
			target = make_output_path(path, "", source_ext);
			overwrite = false;
		}
	}

	if (!save_pixbuf(pixbuf, target, out_format, quality, overwrite, out message)) {
		error = message;
		return false;
	}

	if (delete_source_after) {
		if (!file_delete(path)) {
			error = "Failed to remove original file: %s".printf(path);
			return false;
		}
		output_path = target;
	}
	else {
		output_path = target;
	}

	return true;
}

// image helpers -----------------------------------------------------------------

private Gdk.Pixbuf? load_image(string path, out string error) {
	error = "";
	try {
		return new Gdk.Pixbuf.from_file(path);
	}
	catch (Error e) {
		error = e.message;
		return null;
	}
}

private string image_format_from_file(string path) {
	try {
		int w, h;
		var fmt = Gdk.Pixbuf.get_file_info(path, out w, out h);
		if (fmt != null) {
			string name = fmt.get_name().down();
			if (name == "jpeg" || name == "jpg") { return "jpeg"; }
			if (name == "png") { return "png"; }
			if (name == "tiff" || name == "tif") { return "tiff"; }
			if (name == "bmp") { return "bmp"; }
			if (name == "ico") { return "ico"; }
		}
	}
	catch (Error e) {
		log_debug("image_format_from_file: %s".printf(e.message));
	}
	// fall back to extension
	return normalize_format(file_get_extension(path).replace(".", "").down());
}

private string normalize_format(string fmt) {
	string f = fmt.down();
	if (f.has_prefix(".")) { f = f.substring(1); }
	switch (f) {
	case "jpg":
	case "jpeg":
		return "jpeg";
	case "png":
		return "png";
	case "tif":
	case "tiff":
		return "tiff";
	case "bmp":
		return "bmp";
	case "ico":
		return "ico";
	default:
		return "";
	}
}

private string extension_for_format(string fmt) {
	switch (fmt) {
	case "jpeg": return ".jpg";
	case "png": return ".png";
	case "tiff": return ".tiff";
	case "bmp": return ".bmp";
	case "ico": return ".ico";
	default: return "." + fmt;
	}
}

private bool is_jpeg_path(string path) {
	string ext = file_get_extension(path).down();
	return (ext == ".jpg") || (ext == ".jpeg") || (ext == ".jpe");
}

private string make_output_path(string input, string suffix, string ext) {
	string title = file_get_title(input);
	string dir = file_parent(input);
	string name;
	if (suffix.length > 0) {
		name = "%s-%s%s".printf(title, suffix, ext);
	}
	else {
		name = "%s%s".printf(title, ext);
	}
	return file_generate_unique_name(path_combine(dir, name));
}

private string make_temp_path(string near_path) {
	string dir = file_parent(near_path);
	return path_combine(dir, ".polo-image-%s.tmp".printf(random_string(10)));
}

private bool copy_file_mode(string source_path, string dest_path) {
	try {
		var info = File.new_for_path(source_path).query_info(
			"unix::mode", FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
		uint32 mode = info.get_attribute_uint32("unix::mode");
		FileUtils.chmod(dest_path, (int)(mode & 0x1FF));
	}
	catch (Error e) {
		// ignore errors preserving mode
	}
	return true;
}

private bool save_pixbuf(Gdk.Pixbuf pixbuf, string target, string format, int quality,
	bool overwrite, out string error) {

	error = "";
	Gdk.Pixbuf save_pb = pixbuf;

	if (format == "ico") {
		int w = save_pb.get_width();
		int h = save_pb.get_height();
		if ((w > 256) || (h > 256)) {
			double sw = (double) 256 / w;
			double sh = (double) 256 / h;
			double scale = (sw < sh) ? sw : sh;
			int nw = (int) Math.round(w * scale);
			int nh = (int) Math.round(h * scale);
			if (nw < 1) { nw = 1; }
			if (nh < 1) { nh = 1; }
			Gdk.Pixbuf? scaled = save_pb.scale_simple(nw, nh, InterpType.HYPER);
			if (scaled == null) {
				error = "Failed to scale image for ICO conversion";
				return false;
			}
			save_pb = scaled;
		}
	}

	string[] keys = {};
	string[] vals = {};
	if (format == "jpeg") {
		keys = { "quality" };
		vals = { quality.to_string() };
	}

	string target_to_write = target;
	string tmp_path = "";
	if (overwrite) {
		tmp_path = make_temp_path(target);
		target_to_write = tmp_path;
	}
	else if (file_exists(target)) {
		// target should already be unique; avoid clobbering it
		error = "Target file already exists: %s".printf(target);
		return false;
	}

	bool ok = false;
	try {
		ok = save_pb.savev(target_to_write, format, keys, vals);
	}
	catch (Error e) {
		error = e.message;
		ok = false;
	}

	if (!ok) {
		if ((tmp_path.length > 0) && file_exists(tmp_path)) {
			file_delete(tmp_path);
		}
		if (error.length == 0) {
			error = "Failed to save image";
		}
		return false;
	}

	if (tmp_path.length > 0) {
		if (file_exists(target)) {
			copy_file_mode(target, tmp_path);
		}
		int rc = FileUtils.rename(tmp_path, target);
		if (rc != 0) {
			if (file_exists(tmp_path)) { file_delete(tmp_path); }
			error = "Failed to replace target file: %s".printf(target);
			return false;
		}
	}

	return true;
}

private Gdk.Pixbuf? apply_saturation(Gdk.Pixbuf src, float saturation, out string error) {
	error = "";
	var dest = new Gdk.Pixbuf(Colorspace.RGB, src.get_has_alpha(), 8, src.get_width(), src.get_height());
	if (dest == null) {
		error = "Failed to allocate image buffer";
		return null;
	}
	src.saturate_and_pixelate(dest, saturation, false);
	return dest;
}

private bool resolve_level(string level, bool boost, out double saturation, out string error) {
	error = "";
	string l = level.down();
	if (boost) {
		switch (l) {
		case "light": saturation = 1.25; return true;
		case "medium": saturation = 1.5; return true;
		case "strong": saturation = 2.0; return true;
		}
	}
	else {
		switch (l) {
		case "light": saturation = 0.75; return true;
		case "medium": saturation = 0.5; return true;
		case "strong": saturation = 0.25; return true;
		}
	}
	// accept numeric values
	Regex re = new Regex("^[0-9]+([.][0-9]+)?$");
	if (re.match(l)) {
		saturation = double.parse(l);
		return true;
	}
	error = "Invalid level: %s (expected light, medium or strong)".printf(level);
	return false;
}

private Gdk.Pixbuf? resize_pixbuf(Gdk.Pixbuf src, int width, int height, out string error) {
	error = "";
	int sw = src.get_width();
	int sh = src.get_height();
	if ((sw <= 0) || (sh <= 0)) {
		error = "Invalid image size";
		return null;
	}
	double scale = 0.0;
	if ((width > 0) && (height > 0)) {
		double sx = (double) width / sw;
		double sy = (double) height / sh;
		scale = (sx < sy) ? sx : sy;
	}
	else if (width > 0) {
		scale = (double) width / sw;
	}
	else if (height > 0) {
		scale = (double) height / sh;
	}
	else {
		error = "No target width or height specified";
		return null;
	}

	if (scale >= 1.0) {
		// Do not upscale
		return null;
	}

	int nw = (int) Math.round(sw * scale);
	int nh = (int) Math.round(sh * scale);
	if (nw < 1) { nw = 1; }
	if (nh < 1) { nh = 1; }

	Gdk.Pixbuf? scaled = src.scale_simple(nw, nh, InterpType.HYPER);
	if (scaled == null) {
		error = "Failed to resize image";
		return null;
	}
	return scaled;
}

private Gdk.Pixbuf? rotate_pixbuf(Gdk.Pixbuf src, string direction, out string error) {
	error = "";
	string d = direction.down();
	switch (d) {
	case "left":
	case "counterclockwise":
	case "ccw":
		return src.rotate_simple(PixbufRotation.COUNTERCLOCKWISE);
	case "right":
	case "clockwise":
	case "cw":
		return src.rotate_simple(PixbufRotation.CLOCKWISE);
	case "flip":
	case "upsidedown":
	case "upside-down":
	case "180":
		return src.rotate_simple(PixbufRotation.UPSIDEDOWN);
	case "flip-horizontal":
	case "mirror-horizontal":
		return src.flip(true);
	case "flip-vertical":
	case "mirror-vertical":
		return src.flip(false);
	case "none":
		return src.copy();
	default:
		error = "Invalid rotation: %s (expected left, right or flip)".printf(direction);
		return null;
	}
}

// PNG optimization -----------------------------------------------------------------

private bool process_optimize_png(string path, bool inplace, out string output_path, out string error) {
	output_path = path;
	error = "";

	if (!is_png_path(path)) {
		error = "Not a PNG image";
		return false;
	}

	if (!cmd_exists("pngcrush")) {
		error = "pngcrush is not installed";
		return false;
	}

	string ext = file_get_extension(path).down();
	if (ext != ".png") { ext = ".png"; }

	string tmp_path = "";
	string target = "";
	if (inplace) {
		target = make_temp_path(path);
		tmp_path = target;
	}
	else {
		target = make_output_path(path, "optimized", ext);
	}

	string[] cmd = { "pngcrush", "-q", "-reduce", "-rem", "alla", path, target };
	string std_out = "";
	string std_err = "";
	int status = run_command(cmd, out std_out, out std_err);

	if ((status != 0) || !file_exists(target)) {
		if (file_exists(target)) { file_delete(target); }
		error = "pngcrush failed";
		if (std_err.strip().length > 0) {
			error += ": " + std_err.strip();
		}
		return false;
	}

	if (inplace) {
		copy_file_mode(path, tmp_path);
		int rc = FileUtils.rename(tmp_path, path);
		if (rc != 0) {
			if (file_exists(tmp_path)) { file_delete(tmp_path); }
			error = "Failed to replace original file: %s".printf(path);
			return false;
		}
		output_path = path;
	}
	else {
		output_path = target;
	}

	return true;
}

private bool is_png_path(string path) {
	string ext = file_get_extension(path).down();
	return (ext == ".png");
}

// command helpers -----------------------------------------------------------------

private int run_command(string[] argv, out string std_out, out string std_err) {
	int status = -1;
	std_out = "";
	std_err = "";
	try {
		Process.spawn_sync(null, argv, null, SpawnFlags.SEARCH_PATH, null, out std_out, out std_err, out status);
	}
	catch (Error e) {
		std_err = e.message;
	}
	return status;
}

// wallpaper -----------------------------------------------------------------

private bool set_wallpaper(string path, out string error) {
	error = "";
	if (!file_exists(path)) {
		error = "File not found";
		return false;
	}
	if (file_is_dir(path)) {
		error = "Not a regular file";
		return false;
	}

	File f = File.new_for_path(path);
	string abs_path = f.get_path();
	string uri = f.get_uri();

	string desktop = Environment.get_variable("XDG_CURRENT_DESKTOP") ?? "";
	string session = Environment.get_variable("DESKTOP_SESSION") ?? "";
	string env = (desktop + " " + session).down();

	// Try desktop specific methods first
	if (env.contains("xfce")) {
		if (try_xfce_wallpaper(abs_path)) { return true; }
	}
	if (env.contains("kde") || env.contains("plasma")) {
		if (cmd_exists("plasma-apply-wallpaperimage")) {
			string so, se;
			int rc = run_command({ "plasma-apply-wallpaperimage", abs_path }, out so, out se);
			if (rc == 0) { return true; }
		}
	}
	if (env.contains("cinnamon")) {
		if (try_gsettings("org.cinnamon.desktop.background", "picture-uri", uri, true)) { return true; }
	}
	if (env.contains("mate")) {
		if (try_gsettings("org.mate.background", "picture-filename", abs_path, false)) { return true; }
	}
	if (env.contains("lxde") || env.contains("pcmanfm")) {
		if (cmd_exists("pcmanfm")) {
			string so, se;
			int rc = run_command({ "pcmanfm", "--set-wallpaper", abs_path }, out so, out se);
			if (rc == 0) { return true; }
		}
	}
	if (env.contains("gnome") || env.contains("unity") || env.contains("pantheon") || env.contains("ubuntu") || env.length == 0) {
		if (try_gnome_wallpaper(uri)) { return true; }
	}

	// Generic fallbacks
	if (env.length > 0 && !env.contains("gnome") && !env.contains("unity") && !env.contains("pantheon") && !env.contains("ubuntu")) {
		if (try_gnome_wallpaper(uri)) { return true; }
	}
	if (cmd_exists("gsettings")) {
		if (try_gsettings("org.gnome.desktop.background", "picture-uri", uri, true)) { return true; }
	}

	if (cmd_exists("feh")) {
		string so, se;
		int rc = run_command({ "feh", "--bg-fill", abs_path }, out so, out se);
		if (rc == 0) { return true; }
	}
	if (cmd_exists("hsetroot")) {
		string so, se;
		int rc = run_command({ "hsetroot", "-fill", abs_path }, out so, out se);
		if (rc == 0) { return true; }
	}
	if (cmd_exists("xwallpaper")) {
		string so, se;
		int rc = run_command({ "xwallpaper", "--zoom", abs_path }, out so, out se);
		if (rc == 0) { return true; }
	}
	if (cmd_exists("nitrogen")) {
		string so, se;
		int rc = run_command({ "nitrogen", "--set-zoom-fill", "--save", abs_path }, out so, out se);
		if (rc == 0) { return true; }
	}

	error = "No supported desktop wallpaper setter found";
	return false;
}

private bool try_gsettings(string schema, string key, string value, bool zoom_option) {
	if (!cmd_exists("gsettings")) { return false; }
	string so, se;
	int rc = run_command({ "gsettings", "set", schema, key, value }, out so, out se);
	if (rc != 0) { return false; }
	if (zoom_option) {
		run_command({ "gsettings", "set", schema, "picture-options", "zoom" }, out so, out se);
	}
	return true;
}

private bool try_gnome_wallpaper(string uri) {
	if (!try_gsettings("org.gnome.desktop.background", "picture-uri", uri, true)) {
		return false;
	}
	string so, se;
	// Dark variant (GNOME 42+); ignore failures if unsupported
	run_command({ "gsettings", "set", "org.gnome.desktop.background", "picture-uri-dark", uri }, out so, out se);
	return true;
}

private bool try_xfce_wallpaper(string abs_path) {
	if (!cmd_exists("xfconf-query")) { return false; }
	string so, se;
	string[] list_cmd = { "xfconf-query", "-c", "xfce4-desktop", "-l" };
	int rc = run_command(list_cmd, out so, out se);
	bool set_any = false;
	if (rc == 0) {
		foreach (string line in so.split("\n")) {
			string prop = line.strip();
			if (prop.length == 0) { continue; }
			if (prop.has_suffix("/last-image")) {
				string s1, s2;
				int r2 = run_command({ "xfconf-query", "-c", "xfce4-desktop", "-p", prop, "-s", abs_path }, out s1, out s2);
				if (r2 == 0) { set_any = true; }
			}
		}
	}
	if (!set_any) {
		string s1, s2;
		int r3 = run_command({ "xfconf-query", "-c", "xfce4-desktop", "-p",
			"/backdrop/screen0/monitor0/workspace0/last-image", "-s", abs_path }, out s1, out s2);
		if (r3 == 0) { set_any = true; }
	}
	return set_any;
}
