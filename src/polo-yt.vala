/*
 * polo-yt.vala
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

/* Polo video download plugin.
 *
 * Lists the available formats of a video URL and downloads the selected one,
 * using yt-dlp (youtube-dl where yt-dlp is not installed). The GUI
 * (VideoDownloadTask and ProgressPanelVideoDownloadTask) drives this program
 * and parses its output:
 *
 *   thumb_url='..',thumb_path='..',title='..',duration='..'   video info
 *   code='..',ext='..',resolution='..',type='..',size='..',note='..'   one per format
 *   [download] ...% of ...MiB at ...MiB/s ETA ...   download progress (yt-dlp format)
 *   E: <message>                                       error (stderr)
 *
 * The format fields feed VideoDownloadFormat, which builds the description and
 * tooltip on the GUI side: "type" selects Audio/Video/Audio+Video, "note"
 * carries the codec, fps and bitrate tokens it parses, "resolution" is
 * WIDTHxHEIGHT and "size" is a formatted byte size. */

using GLib;
using Gee;

using TeeJee.Logging;
using TeeJee.FileSystem;
using TeeJee.ProcessHelper;
using TeeJee.System;
using TeeJee.Misc;
using TeeJee.PoloPlugin;

private const string HELP_TEXT =
	"Syntax: polo-yt <command> [options]\n"
	+ "\n"
	+ "Commands:\n"
	+ "  list --url <url>                         List available formats\n"
	+ "  download --url <url> --format <format> --output <template>\n"
	+ "                                           Download the selected format\n"
	+ "\n"
	+ "Options:\n"
	+ "  --url <url>            Web page URL\n"
	+ "  --format <format>      Format code from 'list' (default: best)\n"
	+ "  --output <template>    Output file name template (yt-dlp syntax)\n"
	+ "  --scripted             Machine readable output (accepted for compatibility)\n"
	+ "  --version              Print plugin version and exit\n"
	+ "  --help                 Show this help\n";

// network timeout for metadata extraction, in seconds
private const int SOCKET_TIMEOUT = 15;

public static int main(string[] args){

	// progress values are printed with printf and parsed with a '.' decimal
	// separator, regardless of the user's locale
	set_numeric_locale("C");

	string command = "";
	string url = "";
	string format = "";
	string output = "";

	for (int k = 1; k < args.length; k++){

		string arg = args[k];

		switch (arg.down()){

		case "--version":
			print_version("polo-yt");
			return 0;

		case "--help":
		case "-h":
			stdout.printf(HELP_TEXT);
			return 0;

		case "--scripted":
			// output is always machine readable; accepted for compatibility
			break;

		case "--url":
			k++;
			if (k >= args.length){
				print_error("Missing value for --url");
				return 1;
			}
			url = args[k];
			break;

		case "--format":
			k++;
			if (k >= args.length){
				print_error("Missing value for --format");
				return 1;
			}
			format = args[k];
			break;

		case "--output":
			k++;
			if (k >= args.length){
				print_error("Missing value for --output");
				return 1;
			}
			output = args[k];
			break;

		case "list":
		case "download":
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
			print_error("Unknown command: %s".printf(arg));
			return 1;
		}
	}

	if (command.length == 0){
		print_error("No command specified");
		stdout.printf(HELP_TEXT);
		return 1;
	}

	if (url.length == 0){
		print_error("URL not specified");
		return 1;
	}

	string tool = find_downloader();

	if (tool.length == 0){
		print_error("Missing dependency: yt-dlp (or youtube-dl)");
		return 1;
	}

	switch (command){
	case "list":
		return list_formats(tool, url);
	case "download":
		if (format.length == 0){ format = "best"; }
		return download_video(tool, url, format, output);
	default:
		return 1;
	}
}

private string find_downloader(){
	if (cmd_exists("yt-dlp")){ return "yt-dlp"; }
	if (cmd_exists("youtube-dl")){ return "youtube-dl"; }
	return "";
}

// list ---------------------------------------------------------------------

private int list_formats(string tool, string url){

	string cache_dir = thumbnail_cache_dir();
	string hash = Checksum.compute_for_string(ChecksumType.MD5, url);

	// drop a previous thumbnail for this URL so the reported path is current
	delete_thumbnail_files(cache_dir, hash);

	var argv = new Gee.ArrayList<string>();
	argv.add(tool);
	argv.add("--dump-single-json");
	argv.add("--no-playlist");
	argv.add("--no-warnings");
	argv.add("--skip-download");
	argv.add("--socket-timeout");
	argv.add(SOCKET_TIMEOUT.to_string());

	if (tool == "yt-dlp"){
		argv.add("--no-simulate"); // --dump-single-json alone implies --simulate
		argv.add("--write-thumbnail");
		argv.add("--convert-thumbnails");
		argv.add("jpg");
		argv.add("--no-color");
	}

	argv.add("--paths");
	argv.add(cache_dir);
	argv.add("--output");
	argv.add("%s.%%(ext)s".printf(hash));
	argv.add("--");
	argv.add(url);

	string std_out = "";
	string std_err = "";
	int status = run_process(argv_from(argv), out std_out, out std_err);

	if (status != 0){
		print_error(first_error_line(std_err, "Failed to fetch video info"), url);
		return 1;
	}

	Json.Object? root = parse_json_object(std_out);

	if (root == null){
		print_error("Could not parse video info", url);
		return 1;
	}

	string title = sanitize_field(get_string(root, "title"));
	if (title.length == 0){ title = get_string(root, "id"); }

	string duration = format_duration(root);
	string thumb_url = get_string(root, "thumbnail");
	string thumb_path = find_thumbnail(cache_dir, hash);

	print_line("thumb_url='%s',thumb_path='%s',title='%s',duration='%s'".printf(
		thumb_url, sanitize_field(thumb_path), title, sanitize_field(duration)));

	Json.Array? formats = get_array(root, "formats");

	if (formats != null){
		for (uint i = 0; i < formats.get_length(); i++){
			var node = formats.get_element(i);
			if ((node == null) || (node.get_node_type() != Json.NodeType.OBJECT)){ continue; }
			output_format(node.get_object(), root);
		}
	}
	else if (root.has_member("url")){
		// a single-file page (generic extractor) has no 'formats' array
		output_format(root, root);
	}

	return 0;
}

private void output_format(Json.Object fmt, Json.Object root){

	string format_id = get_string(fmt, "format_id");
	string ext = get_string(fmt, "ext");
	string vcodec = get_string(fmt, "vcodec");
	string acodec = get_string(fmt, "acodec");
	string resolution = get_string(fmt, "resolution");
	string format_note = get_string(fmt, "format_note");

	// storyboards and other non-media entries (mhtml images, thumbnails, ...)
	if ((ext == "mhtml") || format_note.down().contains("storyboard")){ return; }
	if (format_id.length == 0){ format_id = ext; }
	if (format_id.length == 0){ return; }

	bool v = codec_present(vcodec);
	bool a = codec_present(acodec);
	bool audio_only_res = resolution.down().contains("audio only");

	string type = "";

	if (audio_only_res){
		type = "audio";
	}
	else if (v && a){
		type = "audio+video";
	}
	else if (v && !a){
		type = (acodec.length > 0) ? "video" : "audio+video";
	}
	else if (a && !v){
		type = "audio";
	}
	else {
		// no codec information (e.g. a direct media file): spells out the
		// containers as a video when a resolution is known, otherwise audio
		if (resolution.length > 0){
			type = "video";
		}
		else if (ext.length > 0){
			type = "video";
		}
		else {
			return;
		}
	}

	string resolution_out = "";
	if ((type == "video") || (type == "audio+video")){
		resolution_out = resolution;
		if (resolution_out.length == 0){
			int64 height = get_int64(fmt, "height");
			int64 width = get_int64(fmt, "width");
			if ((width > 0) && (height > 0)){
				resolution_out = "%lldx%lld".printf(width, height);
			}
		}
	}

	int64 size_bytes = get_int64(fmt, "filesize");
	if (size_bytes <= 0){ size_bytes = get_int64(fmt, "filesize_approx"); }
	if (size_bytes <= 0){ size_bytes = estimate_size(fmt, root); }

	string size = (size_bytes > 0) ? format_size(size_bytes) : "";

	string note = build_note(type, vcodec, acodec, ext, fmt);

	print_line("code='%s',ext='%s',resolution='%s',type='%s',size='%s',note='%s'".printf(
		sanitize_field(format_id),
		sanitize_field(ext),
		sanitize_field(resolution_out),
		sanitize_field(type),
		sanitize_field(size),
		sanitize_field(note)));
}

private bool codec_present(string codec){
	return (codec.length > 0) && (codec.down() != "none");
}

/* Builds the 'note' field parsed by VideoDownloadFormat:
 *
 *   video: "avc1 25fps 4688k"          audio: "opus 160k"
 *   both:  "avc1 25fps 4688k, m4a 128k"
 *
 * The GUI recognises the codec families avc1/vp8/vp9 and opus/vorbis/m4a
 * (mp4a), the frame rate as Nfps and bitrates as Nk, so the tokens are
 * normalised to those spellings. */

private string build_note(string type, string vcodec, string acodec, string ext, Json.Object fmt){

	var video_tokens = new ArrayList<string>();
	var audio_tokens = new ArrayList<string>();

	if ((type == "video") || (type == "audio+video")){

		string family = video_codec_family(vcodec);
		if (family.length > 0){ video_tokens.add(family); }

		double fps = get_double(fmt, "fps");
		if (fps > 0.5){
			video_tokens.add("%dfps".printf((int) Math.round(fps)));
		}

		int64 vbitrate = bitrate_kbps(fmt, "vbr");
		if (vbitrate <= 0){ vbitrate = bitrate_kbps(fmt, "tbr"); }
		if (vbitrate > 0){
			video_tokens.add("%lldk".printf(vbitrate));
		}
	}

	if ((type == "audio") || (type == "audio+video")){

		string family = audio_codec_family(acodec, ext);
		if (family.length > 0){ audio_tokens.add(family); }

		int64 abitrate = bitrate_kbps(fmt, "abr");
		if (abitrate <= 0){ abitrate = bitrate_kbps(fmt, "tbr"); }
		if (abitrate > 0){
			audio_tokens.add("%lldk".printf(abitrate));
		}
	}

	string video_part = string.joinv(" ", video_tokens.to_array());
	string audio_part = string.joinv(" ", audio_tokens.to_array());

	if ((video_part.length > 0) && (audio_part.length > 0)){
		return "%s, %s".printf(video_part, audio_part);
	}
	if (video_part.length > 0){ return video_part; }

	return audio_part;
}

private string video_codec_family(string vcodec){

	string s = vcodec.down();
	if (s.length == 0){ return ""; }

	if (s.has_prefix("avc") || s.has_prefix("h264") || s.has_prefix("x264")){ return "avc1"; }
	if (s.has_prefix("vp8")){ return "vp8"; }
	if (s.has_prefix("vp09") || s.has_prefix("vp9")){ return "vp9"; }
	if (s.has_prefix("hev") || s.has_prefix("hvc") || s.has_prefix("hevc") || s.has_prefix("h265")){ return "hevc"; }
	if (s.has_prefix("av01") || s.has_prefix("av1")){ return "av1"; }

	return "";
}

private string audio_codec_family(string acodec, string ext){

	string s = acodec.down();
	if (s.length == 0){
		// codec not reported: infer the usual codec from the container
		string e = ext.down();
		if ((e == "mp4") || (e == "m4a")){ return "m4a"; }
		if (e == "webm"){ return "opus"; }
		return "";
	}

	if (s.contains("opus")){ return "opus"; }
	if (s.contains("vorbis")){ return "vorbis"; }
	if (s.contains("mp4a") || s.contains("aac")){ return "m4a"; }
	if (s.contains("mp3")){ return "mp3"; }

	return "";
}

private int64 bitrate_kbps(Json.Object fmt, string key){

	double value = get_double(fmt, key);
	if (value <= 0){ return 0; }

	return (int64) Math.round(value);
}

/* Duration in seconds, counted from the metadata when the format entry has no
 * filesize (HLS/DASH entries often do not) */

private int64 estimate_size(Json.Object fmt, Json.Object root){

	double duration = get_double(root, "duration");
	if (duration <= 0){ return 0; }

	double tbr = get_double(fmt, "tbr"); // kbit/s
	if (tbr <= 0){ return 0; }

	// tbr is in kilobits per second; convert to bytes
	return (int64) (tbr * 1000.0 / 8.0 * duration);
}

private string format_size(int64 bytes){

	if (bytes >= 1024LL * 1024LL * 1024LL){
		return "%.2f GiB".printf(bytes / (1024.0 * 1024.0 * 1024.0));
	}
	if (bytes >= 1024LL * 1024LL){
		return "%.2f MiB".printf(bytes / (1024.0 * 1024.0));
	}
	if (bytes >= 1024LL){
		return "%.2f KiB".printf(bytes / 1024.0);
	}

	return "%lld B".printf(bytes);
}

private string format_duration(Json.Object root){

	string txt = get_string(root, "duration_string");
	if (txt.length > 0){ return txt; }

	double duration = get_double(root, "duration");
	if (duration <= 0){ return ""; }

	int total = (int) Math.round(duration);
	int hours = total / 3600;
	int minutes = (total % 3600) / 60;
	int seconds = total % 60;

	if (hours > 0){
		return "%d:%02d:%02d".printf(hours, minutes, seconds);
	}

	return "%d:%02d".printf(minutes, seconds);
}

// download -----------------------------------------------------------------

// progress template used with yt-dlp; polo-yt rewrites it to the format the GUI parses
private const string PROGRESS_MARKER = "POLO_PROGRESS|";

private int download_video(string tool, string url, string format, string output){

	var argv = new Gee.ArrayList<string>();
	argv.add(tool);
	argv.add("--newline");        // progress as separate lines, not \r
	argv.add("--no-playlist");
	argv.add("--no-warnings");
	argv.add("--format");
	argv.add(format);

	if (output.length > 0){
		argv.add("--output");
		argv.add(output);
	}

	if (tool == "yt-dlp"){
		argv.add("--no-color");
		argv.add("--progress-template");
		argv.add("download:" + PROGRESS_MARKER
			+ "%(progress.downloaded_bytes)s|%(progress.total_bytes)s"
			+ "|%(progress.total_bytes_estimate)s|%(progress.speed)s"
			+ "|%(progress.eta)s|%(progress.fragment_index)s|%(progress.fragment_count)s");
	}

	argv.add("--");
	argv.add(url);

	var error_lines = new ArrayList<string>();
	var progress = new ProgressWriter();

	int status = run_process_stream(argv_from(argv),
		(line, is_stderr) => {
			// progress lines are rewritten into the format the GUI parses;
			// the rest of yt-dlp's chatter is dropped
			if (line.has_prefix(PROGRESS_MARKER)){
				string out_line = progress.update(line);
				if (out_line.length > 0){ print_line(out_line); }
			}
		},
		(line, is_stderr) => {
			error_lines.add(line);
		});

	if (status != 0){
		if (status == -1){
			// terminated by a signal: the user cancelled the download
			return 1;
		}

		string message = first_error_line(string.joinv("\n", error_lines.to_array()),
			"Download failed");
		print_error(message, url);
		return 1;
	}

	// yt-dlp can exit 0 while still reporting a recoverable error; report an
	// explicit ERROR line if present
	foreach (string line in error_lines){
		if (line.strip().has_prefix("ERROR:")){
			print_error(first_error_line(line, "Download failed"), url);
			return 1;
		}
	}

	return 0;
}

/* Converts yt-dlp progress samples into the single line the GUI parses:
 *
 *   [download]   4.8% of 21.77MiB at 343.95KiB/s ETA 01:01
 *
 * The GUI regex accepts only the exact shape "N.N% of N.NNiB at N.NNiB/s ETA
 * H:MM:SS", while yt-dlp prints estimates with '~', "Unknown B/s" and
 * "Unknown" for the ETA. Rewriting here keeps the GUI parser untouched.
 *
 * HLS/DASH downloads need special care: they arrive as fragments, and yt-dlp's
 * total_bytes is NA while total_bytes_estimate only describes the current
 * fragment, so dividing downloaded bytes by it shows 100% for the whole
 * transfer. Progress therefore comes from the fragment counter and the total
 * is extrapolated from the bytes downloaded so far, which converges to the
 * real size as the transfer completes. */

private class ProgressWriter : GLib.Object{

	private const double EMIT_SECONDS = 0.5;
	private const double EMIT_PERCENT = 1.0;

	private string last_line = "";
	private double last_emit_time = 0.0;
	private GLib.Timer timer;

	public ProgressWriter(){
		timer = new GLib.Timer();
		timer.start();
	}

	public string update(string line){

		string txt = line[PROGRESS_MARKER.length : line.length].strip();
		var fields = txt.split("|");

		if (fields.length < 7){ return ""; }

		int64 downloaded = parse_int64(fields[0]);
		int64 total = parse_int64(fields[1]);
		int64 estimate = parse_int64(fields[2]);
		double speed = parse_double(fields[3]);
		int64 eta = parse_int64(fields[4]);
		int64 fragment_index = parse_int64(fields[5]);
		int64 fragment_count = parse_int64(fields[6]);

		bool fragmented = (total <= 0) && (fragment_count > 1);

		int64 shown_total = 0;
		double percent = 0.0;

		if (fragmented){

			/* fragment_index counts the fragment being downloaded (1 based;
			 * it reaches fragment_count at the end), and downloaded_bytes is
			 * cumulative across all fragments. Project the file size from
			 * the bytes received so far; it converges to the real size by
			 * the last fragment. */
			if ((fragment_index <= 0) || (fragment_index > fragment_count)){ return ""; }

			percent = (fragment_index * 100.0) / fragment_count;
			if (percent > 100.0){ percent = 100.0; }

			shown_total = (int64) ((double) downloaded * fragment_count / fragment_index);
		}
		else {
			shown_total = (total > 0) ? total : estimate;
			if ((shown_total <= 0) || (downloaded < 0)){ return ""; }

			percent = (downloaded * 100.0) / shown_total;
			if ((percent < 0.0) || (percent > 100.0)){ return ""; }
		}

		if (shown_total <= 0){ return ""; }

		// throttle: the GUI only needs a few updates per second
		double now = timer.elapsed();
		double last_percent = previous_percent();

		bool finished = (percent >= 100.0) && (last_percent < 100.0);
		bool changed = (percent - last_percent) >= EMIT_PERCENT;
		bool due = (now - last_emit_time) >= EMIT_SECONDS;

		if (!finished && !changed && !due){ return ""; }
		if (!finished && (last_percent > 0.0) && (percent < last_percent)){
			percent = last_percent; // never go backwards
		}

		string size_txt = split_size(shown_total);
		string speed_txt = split_size((int64) speed);
		if ((size_txt.length == 0) || (speed_txt.length == 0)){ return ""; }

		string eta_txt = format_eta(eta);
		if (eta_txt.length == 0){
			if (speed > 0.0){
				double remaining = (shown_total * (1.0 - percent / 100.0)) / speed;
				if (remaining < 0.0){ remaining = 0.0; }
				eta_txt = format_eta((int64) remaining);
			}
			else {
				eta_txt = "00:00:00";
			}
		}

		string out_line = "[download] %5.1f%% of %7s at %7s/s ETA %s".printf(
			percent, size_txt, speed_txt, eta_txt);

		if (!finished && (out_line == last_line)){ return ""; }

		last_line = out_line;
		last_emit_time = now;

		return out_line;
	}

	private double previous_percent(){

		if (last_line.length == 0){ return 0.0; }

		int start = last_line.index_of("[download]");
		if (start < 0){ return 0.0; }

		string rest = last_line[start + 10 : last_line.length].strip();
		int percent_index = rest.index_of("%");
		if (percent_index < 0){ return 0.0; }

		return parse_double(rest[0 : percent_index]);
	}
}

/* Formats a byte count as "N.NNiB". The GUI regex requires a decimal number
 * followed by KiB, MiB or GiB, and its parser only reads the first letter of
 * the unit, so a size must never be shown as "N.NNB"; sizes below 1 KiB are
 * shown in KiB, which also keeps the unit stable while a download starts. */

private string split_size(int64 bytes){

	if (bytes <= 0){ return ""; }

	if (bytes >= 1024LL * 1024LL * 1024LL){
		return "%.2fGiB".printf(bytes / (1024.0 * 1024.0 * 1024.0));
	}
	if (bytes >= 1024LL * 1024LL){
		return "%.2fMiB".printf(bytes / (1024.0 * 1024.0));
	}

	return "%.2fKiB".printf(bytes / 1024.0);
}

private string format_eta(int64 seconds){

	if (seconds < 0){ return ""; }

	int64 hours = seconds / 3600;
	int64 minutes = (seconds % 3600) / 60;
	int64 secs = seconds % 60;

	return "%02lld:%02lld:%02lld".printf(hours, minutes, secs);
}

private int64 parse_int64(string text){

	if ((text == null) || (text.strip().length == 0)){ return 0; }

	int64 value = 0;
	if (int64.try_parse(text.strip(), out value)){ return value; }
	return 0;
}

private double parse_double(string text){

	if ((text == null) || (text.strip().length == 0)){ return 0.0; }

	double value = 0.0;
	if (double.try_parse(text.strip(), out value)){ return value; }
	return 0.0;
}

/* First useful line of yt-dlp's stderr: "ERROR: ..." lines are preferred */

private string first_error_line(string std_err, string fallback){

	if (std_err != null){
		foreach (string line in std_err.split("\n")){
			string txt = line.strip();
			if (txt.has_prefix("ERROR:")){
				string msg = txt[6 : txt.length].strip();
				if (msg.length > 0){ return msg; }
			}
		}
		foreach (string line in std_err.split("\n")){
			string txt = line.strip();
			if (txt.length == 0){ continue; }
			if (txt.has_prefix("WARNING:")){ continue; }
			return txt;
		}
	}

	return fallback;
}

// thumbnails ---------------------------------------------------------------

private string thumbnail_cache_dir(){
	string dir = path_combine(Environment.get_user_cache_dir(), "polo/yt-thumbnails");
	DirUtils.create_with_parents(dir, 0755);
	return dir;
}

private void delete_thumbnail_files(string dir, string hash){

	try{
		var folder = File.new_for_path(dir);
		if (!folder.query_exists()){ return; }

		var enumerator = folder.enumerate_children("standard::name", FileQueryInfoFlags.NONE);
		FileInfo? info;
		var to_delete = new ArrayList<string>();

		while ((info = enumerator.next_file()) != null){
			string name = info.get_name();
			if (name.has_prefix(hash + ".")){
				to_delete.add(path_combine(dir, name));
			}
		}

		foreach (string path in to_delete){
			FileUtils.unlink(path);
		}
	}
	catch(Error e){
		// cache maintenance is best effort
	}
}

private string find_thumbnail(string dir, string hash){

	string best = "";
	int64 best_time = -1;

	try{
		var folder = File.new_for_path(dir);
		if (!folder.query_exists()){ return ""; }

		var enumerator = folder.enumerate_children(
			"standard::name,time::modified",
			FileQueryInfoFlags.NOFOLLOW_SYMLINKS);

		FileInfo? info;

		while ((info = enumerator.next_file()) != null){
			string name = info.get_name();
			if (!name.has_prefix(hash + ".")){ continue; }
			if (name.has_suffix(".part")){ continue; }

			int64 modified = (int64) info.get_attribute_uint64(FileAttribute.TIME_MODIFIED);
			if (modified >= best_time){
				best_time = modified;
				best = path_combine(dir, name);
			}
		}
	}
	catch(Error e){
		return best;
	}

	return best;
}

// json helpers -------------------------------------------------------------

private Json.Object? parse_json_object(string json){

	if ((json == null) || (json.strip().length == 0)){ return null; }

	try{
		var parser = new Json.Parser();
		parser.load_from_data(json, -1);

		var root = parser.get_root();
		if ((root == null) || (root.get_node_type() != Json.NodeType.OBJECT)){ return null; }

		return root.get_object();
	}
	catch(Error e){
		return null;
	}
}

private Json.Array? get_array(Json.Object obj, string key){

	var node = obj.get_member(key);
	if ((node == null) || (node.get_node_type() != Json.NodeType.ARRAY)){ return null; }

	return node.get_array();
}

private string get_string(Json.Object obj, string key){

	var node = obj.get_member(key);
	if (node == null){ return ""; }

	string? value = node.get_string();
	return (value != null) ? value : "";
}

private double get_double(Json.Object obj, string key){

	var node = obj.get_member(key);
	if ((node == null) || (node.get_node_type() != Json.NodeType.VALUE)){ return 0.0; }

	var value = node.get_value();

	if (value.holds(typeof(int64))){ return (double) value.get_int64(); }
	if (value.holds(typeof(double))){ return value.get_double(); }

	return 0.0;
}

private int64 get_int64(Json.Object obj, string key){

	var node = obj.get_member(key);
	if ((node == null) || (node.get_node_type() != Json.NodeType.VALUE)){ return 0; }

	var value = node.get_value();

	if (value.holds(typeof(int64))){ return value.get_int64(); }
	if (value.holds(typeof(double))){ return (int64) value.get_double(); }

	return 0;
}

/* Fields are embedded in single quoted, comma separated records on one line;
 * strip characters that would break the line based parsing */

private string sanitize_field(string value){

	if (value == null){ return ""; }

	string txt = value.replace("\n", " ").replace("\r", " ").replace("\t", " ");

	return txt;
}
