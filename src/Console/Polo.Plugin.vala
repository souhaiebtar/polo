/*
 * Polo.Plugin.vala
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

using GLib;

namespace TeeJee.PoloPlugin{

	/* Shared helpers for the Polo command-line plugins
	 * (polo-pdf, polo-iso, polo-yt, polo-clamav).
	 *
	 * The plugins talk to the GUI through stdout/stderr only:
	 *   - stdout: progress and machine readable results
	 *   - stderr: lines prefixed with "E:" for errors
	 * Only lines that the GUI parses should be printed, and output must be
	 * flushed as it is produced so that progress bars move while a long
	 * command (dd, yt-dlp, clamscan) is still running. */

	// plugin version reported by '<command> --version' as '<name>:<version>'
	public const int PLUGIN_VERSION = 18080;

	public void print_version(string command){
		stdout.printf("%s:%d\n", command, PLUGIN_VERSION);
		stdout.flush();
	}

	public delegate void OutputLineHandler(string line, bool is_stderr);

	/* Builds a spawn vector from an argument list.
	 *
	 * Gee.ArrayList.to_array() returns an array that is NOT null terminated,
	 * so execve() reads past the end of it and fails with EFAULT ("Bad
	 * address") on some systems. Every argument vector passed to spawn must
	 * therefore be built with this helper instead of to_array(). */

	public string[] argv_from(Gee.ArrayList<string> args){

		string[] out = new string[args.size + 1];
		for (int i = 0; i < args.size; i++){ out[i] = args[i]; }
		out[args.size] = null;

		return out;
	}

	/* Runs a command and collects its output in memory.
	 * Used for short, quiet commands (qpdf, ghostscript) where streaming is
	 * not needed; buffering avoids spawning reader threads. */

	public int run_process(string[] argv, out string std_out, out string std_err){

		int status = -1;
		std_out = "";
		std_err = "";

		try{
			Process.spawn_sync(null, argv, null, SpawnFlags.SEARCH_PATH, null,
				out std_out, out std_err, out status);
		}
		catch(Error e){
			std_err = e.message;
			return -1;
		}

		if (std_out == null) { std_out = ""; }
		if (std_err == null) { std_err = ""; }

		return status;
	}

	/* Same as run_process(), when only the exit status and errors matter */

	public int run_process_quiet(string[] argv, out string std_err){
		string std_out;
		return run_process(argv, out std_out, out std_err);
	}

	/* Runs a command with its output discarded */

	public int run_process_silent(string[] argv){
		string std_out, std_err;
		return run_process(argv, out std_out, out std_err);
	}

	private class StreamReader : GLib.Object{

		public int fd = -1;
		public bool is_stderr = false;
		public unowned OutputLineHandler? handler = null;

		public bool run(){

			var stream = new UnixInputStream(this.fd, false);
			var dis = new DataInputStream(stream);
			dis.newline_type = DataStreamNewlineType.ANY; // progress bars use '\r'

			try{
				string? line = dis.read_line(null);
				while (line != null){
					if (this.handler != null){
						this.handler(line, this.is_stderr);
					}
					line = dis.read_line(null);
				}
			}
			catch(Error e){
				// stream closed: nothing more to read
			}

			return true;
		}
	}

	/* Runs a command, streaming every stdout/stderr line to the given handlers
	 * while the command is running. Both pipes are drained in separate threads
	 * so that a chatty child cannot block on a full pipe. Returns the exit
	 * status, or -1 if the command could not be started or was killed. */

	public int run_process_stream(string[] argv, OutputLineHandler? on_stdout, OutputLineHandler? on_stderr){

		int stdin_fd = -1;
		int stdout_fd = -1;
		int stderr_fd = -1;
		Pid pid = 0;

		try{
			Process.spawn_async_with_pipes(null, argv, null,
				SpawnFlags.SEARCH_PATH | SpawnFlags.DO_NOT_REAP_CHILD, null,
				out pid, out stdin_fd, out stdout_fd, out stderr_fd);
		}
		catch(Error e){
			if (on_stderr != null) { on_stderr(e.message, true); }
			return -1;
		}

		Posix.close(stdin_fd); // child reads no input

		var reader_out = new StreamReader();
		reader_out.fd = stdout_fd;
		reader_out.is_stderr = false;
		reader_out.handler = on_stdout;

		var reader_err = new StreamReader();
		reader_err.fd = stderr_fd;
		reader_err.is_stderr = true;
		reader_err.handler = on_stderr;

		var thread_out = new Thread<bool>("polo-stdout", reader_out.run);
		var thread_err = new Thread<bool>("polo-stderr", reader_err.run);

		thread_out.join();
		thread_err.join();

		Posix.close(stdout_fd);
		Posix.close(stderr_fd);

		int status = 0;
		int rc = 0;
		while (true){
			rc = Posix.waitpid(pid, out status, 0);
			if (rc >= 0) { break; }
			if (Posix.errno != Posix.EINTR) { break; }
		}

		Process.close_pid(pid);

		if (rc < 0) { return -1; }

		if (Process.if_exited(status)) { return Process.exit_status(status); }

		return -1; // killed by a signal (cancelled by the user)
	}

	/* Prints an error line on stderr; the GUI collects these lines and shows
	 * them as the error message of the running task */

	public void print_error(string message, string? prefix = null){
		string txt = (prefix != null) ? "%s: %s".printf(prefix, message) : message;
		stderr.printf("E: %s\n", txt);
		stderr.flush();
	}

	/* Prints a progress/result line on stdout and flushes it immediately so
	 * that the GUI sees it while the command is still running */

	public void print_line(string line){
		stdout.printf("%s\n", line);
		stdout.flush();
	}
}
