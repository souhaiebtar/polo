/*
 * BulkRenamer.vala
 *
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

using TeeJee.FileSystem;
using TeeJee.Misc;

/* The name transformation used by the bulk rename dialog, kept separate from
 * the widgets so it can be tested on its own. */

public enum BulkNameTransform {
	NONE,
	LOWER,
	UPPER,
	TITLE
}

public enum BulkNumberMode {
	NONE,
	PREFIX,
	SUFFIX
}

public class BulkRenameOptions : GLib.Object{

	public string find = "";
	public string replace = "";
	public bool use_regex = false;
	public bool match_case = false;
	public BulkNameTransform transform = BulkNameTransform.NONE;
	public BulkNumberMode number_mode = BulkNumberMode.NONE;
	public int start = 1;
	public int step = 1;
	public int digits = 2;
	public string new_extension = "";
}

public class BulkRenameResult : GLib.Object{
	public string new_name = "";
	public string error = "";
}

public class BulkRenamer : GLib.Object{

	public static Gee.ArrayList<BulkRenameResult> compute(Gee.ArrayList<string> names, BulkRenameOptions options){

		var results = new Gee.ArrayList<BulkRenameResult>();

		Regex? regex = null;

		if (options.use_regex && (options.find.length > 0)){
			try {
				RegexCompileFlags flags = 0;
				if (!options.match_case){ flags |= RegexCompileFlags.CASELESS; }
				regex = new Regex(options.find, flags, 0);
			}
			catch (Error e){
				// invalid expression: names stay unchanged, the caller reports it
				regex = null;
			}
		}

		int number = options.start;

		foreach (string name in names){

			var res = new BulkRenameResult();

			string result = name;

			// 1. find/replace on the whole name
			if (options.find.length > 0){
				if (options.use_regex && (regex != null)){
					try {
						result = regex.replace(name, -1, 0, options.replace);
					}
					catch (Error e){
						res.error = e.message;
					}
				}
				else if (options.match_case){
					result = name.replace(options.find, options.replace);
				}
				else{
					result = replace_ignore_case(name, options.find, options.replace);
				}
			}

			// 2. case transform (applied to the name only; the extension's case
			// is preserved unless an extension was explicitly given)
			string ext_before = file_get_extension(result);
			string body = result;
			if (ext_before.length > 0){
				body = result.substring(0, result.length - ext_before.length);
			}

			switch (options.transform){
			case BulkNameTransform.LOWER:
				body = body.down();
				break;
			case BulkNameTransform.UPPER:
				body = body.up();
				break;
			case BulkNameTransform.TITLE:
				body = to_title_case(body);
				break;
			case BulkNameTransform.NONE:
				break;
			}

			result = body + ext_before;

			// 3. extension: applies to the part after the last dot
			if (options.new_extension.length > 0){
				string ext_new = options.new_extension;
				if (!ext_new.has_prefix(".")){
					ext_new = "." + ext_new;
				}

				string old_ext = file_get_extension(result);
				string title = result;
				if (old_ext.length > 0){
					title = result.substring(0, result.length - old_ext.length);
				}
				result = title + ext_new;
			}

			// 4. numbering: prefix before the name, suffix before the extension
			if (options.number_mode != BulkNumberMode.NONE){
				string num = "%0*d".printf(options.digits, number);

				if (options.number_mode == BulkNumberMode.PREFIX){
					result = num + result;
				}
				else{
					string result_ext = file_get_extension(result);
					string result_title = result;
					if (result_ext.length > 0){
						result_title = result.substring(0, result.length - result_ext.length);
					}
					result = result_title + num + result_ext;
				}

				number += options.step;
			}

			// 5. validation
			if (result.length == 0){
				res.error = "Name cannot be empty";
			}
			else if (result.contains("/")){
				res.error = "Name contains an invalid character";
			}
			else if ((result == ".") || (result == "..")){
				res.error = "Invalid file name";
			}

			res.new_name = result;
			results.add(res);
		}

		return results;
	}

	public static string replace_ignore_case(string text, string find, string replace){

		if (find.length == 0){ return text; }

		string low_text = text.down();
		string low_find = find.down();

		var sb = new StringBuilder();
		int pos = 0;

		while (true){
			int index = low_text.index_of(low_find, pos);
			if (index < 0){
				sb.append(text.substring(pos, text.length - pos));
				break;
			}
			sb.append(text.substring(pos, index - pos));
			sb.append(replace);
			pos = index + find.length;
		}

		return sb.str;
	}

	public static string to_title_case(string text){

		var sb = new StringBuilder();
		bool new_word = true;

		int pos = 0;
		unichar c;

		while (text.get_next_char(ref pos, out c)){

			if ((c == ' ') || (c == '-') || (c == '_') || (c == '.')){
				sb.append_unichar(c);
				new_word = true;
			}
			else if (new_word){
				sb.append_unichar(c.toupper());
				new_word = false;
			}
			else{
				sb.append_unichar(c);
			}
		}

		return sb.str;
	}
}
