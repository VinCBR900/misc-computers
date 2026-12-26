// Copyright (c) 2023 Tholin (89Mods), licensed under the MIT License, see LICENSE
// Modifications Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
//
// MC14500 assembler -- v1.1
//
// NOTE: this C# assembler is no longer maintained. The assembler of the repository is the
//   single-file C program asm14500.c (same source language, macros.txt and outputs; adds the
//   callhi / register optimisations, lint, a fuller listing and the Symbols table; builds
//   with gcc, clang or tcc). Program.cs is kept as Tholin's original plus rset; the
//   optimising C# draft that asm14500.c was ported from is archive/Program_v1.2.cs.txt.
//
// USAGE (run from the folder that holds macros.txt, normally MC14500/ASM):
//   mcs -out:asm.exe Program.cs            build with Mono (ASM.csproj builds it with .NET 7)
//   mono asm.exe interp/mcbasic.asm        assemble
//   Input: one source file. A line that starts with a blank is an instruction (native,
//   macro from macros.txt, or the rset directive); any other line is a label ("name:")
//   or a symbol ("name equ value"); ';' starts a comment; "end" stops the assembly.
//   Output, next to the source: <name>.bin (raw ROM image), <name>.txt (one hex byte
//   per line, $readmemh format), <name>.lst (symbol table and one line per byte).
//   Full description: MC14500/BASIC/tools/simulator_and_assembler.md; directive and
//   macro reference: MC14500/ASM/instructions.md.
//
// HISTORY
//   v1.1 -- rset directive (RAM initialisation with the fewest instructions, see
//           instructions.md); pass 1 appends instructions through AddInstruction.
//           Output for sources that do not use rset is byte-identical to v1.0
//           (checked on every .asm in MC14500/ASM). Old version in archive/Program_v1.0.cs.txt
//           (not .cs: ASM.csproj compiles every .cs file below it).
//   v1.0 -- the assembler as written by Tholin / 89Mods.
using System;
using System.IO;
using System.Collections.Generic;
using System.Text;
using System.Text.RegularExpressions;

namespace TholinStuff {
	struct CodeLine {
		public CodeLine(string s, int u) {
			line = s;
			lineNum = u;
			nextAddress = -1;
		}
		public string line { get; }
		public int lineNum { get; }
		public int nextAddress { get; set; }
	}
	class Macro {
		private string instr;
		private string[] args;
		private string[] lines;
		
		public Macro(string def, string[] lines) {
			string[] parts = def.Split(new char[0], StringSplitOptions.RemoveEmptyEntries);
			if(parts.Length == 0 || parts.Length > 2 || parts[0].StartsWith("$")) throw new Exception($"Invalid macro definition: {def}");
			instr = parts[0];
			if(parts.Length == 1) args = null;
			else {
				args = parts[1].Split(",");
				for(int i = 0; i < args.Length; i++) {
					args[i] = args[i].Trim();
				}
			}
			foreach(string s in lines) {
				if(string.IsNullOrEmpty(s.Trim())) throw new Exception($"Empty line in macro definition: {def}");
			}
			this.lines = lines;
		}
		
		public bool Matches(string line) {
			if(string.IsNullOrEmpty(line.Trim())) return false;
			string[] parts = line.Split(new char[0], StringSplitOptions.RemoveEmptyEntries);
			if(!parts[0].Equals(instr)) return false;
			if(parts.Length == 1) {
				return args == null;
			}else {
				if(args == null) return false;
				string[] largs = parts[1].Split(",");
				if(largs.Length != args.Length) return false;
				for(int i = 0; i < args.Length; i++) {
					if(args[i].StartsWith("$")) continue;
					if(args[i].Equals("[inreg]")) {
						if(string.Equals("[inreg]", largs[i], StringComparison.OrdinalIgnoreCase)) return true; //For internal use only, so macro length calculations can proceed normaly
						if(!string.Equals("dia", largs[i], StringComparison.OrdinalIgnoreCase) && !string.Equals("dib", largs[i], StringComparison.OrdinalIgnoreCase) && !string.Equals("3", largs[i]) && !string.Equals("4", largs[i])) return false;
						else return true;
					}
					if(!string.Equals(args[i], largs[i], StringComparison.OrdinalIgnoreCase)) return false;
				}
				return true;
			}
		}
		
		public string[] Resolve(string[] sargs, int nextAddress) {
			if(args != null && sargs.Length != args.Length) return null;
			if(args == null && sargs.Length != 0) return null;
			Dictionary<string, string> dargs = new Dictionary<string, string>();
			if(args != null) for(int i = 0; i < args.Length; i++) {
				string key = args[i];
				if(key.StartsWith("$")) key = key.Substring(1);
				dargs.Add(key, sargs[i]);
			}
			
			string[] res = new string[lines.Length];
			for(int i = 0; i < lines.Length; i++) {
				string line = lines[i];
				string[] parts = line.Split(new char[0], StringSplitOptions.RemoveEmptyEntries);
				res[i] = parts[0];
				if(parts.Length != 1) {
					parts = parts[1].Split(",");
					for(int j = 0; j < parts.Length; j++) {
						string part = parts[j];
						if(part.StartsWith("$")) {
							string key = part.Substring(1);
							if(key.Contains('.')) {
								string[] keyParts = key.Split('.');
								if(keyParts.Length != 2) return null;
								if(!dargs.ContainsKey(keyParts[0])) return null;
								uint val = uint.Parse(dargs[keyParts[0]]);
								uint bit;
								bool inv = keyParts[1].EndsWith("!");
								if(inv) keyParts[1] = keyParts[1].Substring(0, keyParts[1].Length - 1);
								if(!uint.TryParse(keyParts[1], out bit)) return null;
								val >>= (int)bit;
								val &= 1;
								if(inv) val ^= 1;
								part = val.ToString();
							}else {
								if(!dargs.ContainsKey(key)) return null;
								part = dargs[key];
							}
						} else if(part.Equals("[inreg]")) {
							string reg = dargs[part];
							if(string.Equals("dia", reg, StringComparison.OrdinalIgnoreCase) || string.Equals("3", reg)) part = "3";
							else if(string.Equals("dib", reg, StringComparison.OrdinalIgnoreCase) || string.Equals("4", reg)) part = "4";
							else return null;
						} else if(part.StartsWith("[next]")) {
							if(nextAddress == -1) {
								Console.WriteLine("Unexpected error resolving [next]! This shouldn’t be happening, please report a bug!");
								return null;
							}
							if(part.Contains('.')) {
								int a = nextAddress;
								string[] keyParts = part.Split('.');
								if(keyParts.Length != 2) return null;
								uint bit;
								if(!uint.TryParse(keyParts[1], out bit)) return null;
								a >>= (int)bit;
								a &= 1;
								part = a.ToString();
							}else part = nextAddress.ToString();
						}
						if(j == 0) res[i] += " ";
						res[i] += part;
						if(j != parts.Length - 1) res[i] += ",";
					}	
				}
			}
			return res;
		}
		
		public int GetLength() {
			return lines.Length;
		}
		
		public string[] GetLines() {
			return this.lines;
		}
	}
	class MC14500ASM {
        private static string[] invalidLabelStarts = {"0","1","2","3","4","5","6","7","8","9",".","$"};
        private static char[] invalidLabelSymbols = {'-', '+', '*', '/', '>', '<', ',', '\\', '\'', '%', '.', '$'};
        
        private static string[] reservedSymbols = {"mar", "rr", "dob", "dr", "dia", "dib", "zf", "cf"};
		
		private List<Macro> macros = new List<Macro>();
		
		public MC14500ASM() {
			string[] lines = File.ReadAllLines("macros.txt");
			bool inMacro = false;
			string macroDef = "$";
			List<string> macroLines = new List<string>();
			for(int i = 0; i < lines.Length + 1; i++) {
				string line = i == lines.Length ? "" : lines[i];
				if(!line.StartsWith("\t")) {
					if(inMacro) {
						string[] macroLinesArr = new string[macroLines.Count];
						for(int j = 0; j < macroLines.Count; j++) macroLinesArr[j] = macroLines[j];
						macroLines.Clear();
						macros.Add(new Macro(macroDef, macroLinesArr));
						inMacro = false;
					}else if(!string.IsNullOrEmpty(line.Trim())) {
						macroDef = line;
						inMacro = true;
					}
				}else {
					if(inMacro) macroLines.Add(line.Trim());
				}
			}
		}
		
		private static bool ParseNum(string s, out uint res) {
			uint temp;
			if(s.StartsWith("0b")) {
				s = s.Substring(2);
				temp = 0;
				for(int i = 0; i < s.Length; i++) {
					temp <<= 1;
					char c = s[i];
					if(c == '1') temp += 1;
					else if(c != '0') {
						res = 0;
						return false;
					}
				}
				res = temp;
				return true;
			}else if(s.StartsWith("0x")) {
				s = s.Substring(2);
				bool a = uint.TryParse(s, System.Globalization.NumberStyles.HexNumber, null, out temp);
				if(!a) res = 0;
				else res = temp;
				return a;
			}else if(s.StartsWith('\'')) {
				if(s.Length != 3 || s[2] != '\'') {
					res = 0;
					return false;
				}
				res = s[1];
				return true;
			}else {
				bool a = uint.TryParse(s, System.Globalization.NumberStyles.None, null, out temp);
				if(!a) res = 0;
				else res = temp;
				return a;
			}
		}
		
		//Might makes this more complex in the future
		private static bool ParseInstrArg(string s, Dictionary<string, uint> symbolTable, out uint res) {
			uint a;
			if(ParseNum(s, out a)) {
				res = a;
				return true;
			}
			if(symbolTable.ContainsKey(s)) {
				res = symbolTable[s];
				return true;
			}
			res = 0;
			return false;
		}
		
		private static bool IsReservedSymbol(string s) {
			foreach(string sym in reservedSymbols) {
				if(string.Equals(sym, s, StringComparison.OrdinalIgnoreCase)) return true;
			}
			return false;
		}
		
		private uint GetMacroLengthRecursive(Macro m) {
			uint count = 0;
			foreach(string s in m.GetLines()) {
				bool hasMatch = false;
				foreach(Macro m2 in macros) {
					if(m2.Matches(s)) {
						hasMatch = true;
						count += GetMacroLengthRecursive(m2);
						break;
					}
				}
				if(!hasMatch) count++;
			}
			return count;
		}
		
		//Pass 1 helper: append one source instruction line and advance the address counter by its (macro-expanded) length.
		private void AddInstruction(List<CodeLine> lines, ref uint ptr, string line, int lineNum) {
			CodeLine cl = new CodeLine(line, lineNum);
			if(lines.Count != 0) {
				CodeLine prev = lines[lines.Count - 1];
				prev.nextAddress = (int)ptr;
				lines[lines.Count - 1] = prev;
			}
			lines.Add(cl);
			bool hasMatch = false;
			foreach(Macro m in macros) {
				if(m.Matches(line)) {
					hasMatch = true;
					ptr += GetMacroLengthRecursive(m);
					break;
				}
			}
			if(!hasMatch) ptr++;
		}
		
		/*
		 * rset -- initialise RAM cells with the fewest instructions.
		 *
		 *   rset <addr>=<value>[, <addr>=<value> ...]
		 *     <addr>   number, 0x.. / 0b.. number, 'c' character or equ symbol, 0..255
		 *     <value>  the same kind of constant (one byte), or a "string": its bytes go
		 *              to <addr>, <addr>+1, ... Escapes in strings: \" \\ \r \n \t \0 \xHH.
		 *              (Comments start at the first ';' and runs of blanks collapse to one,
		 *              even inside a string: write \x3B for ';' and \x20 for extra blanks.)
		 *   e.g.  rset IPLO=85, IPHI=0, 85="PR\"MC14500 pBASIC V1.1\r"
		 *
		 * Why: ldmi costs 18 bytes per cell (9 for ldi mar, 8 for ldi dob, 1 for str), but
		 * mar and dob are shift registers, so after one store the next one only needs the
		 * bits that differ from what is already shifted in. rset therefore stores the cells
		 * in whatever order needs the fewest bit-stream instructions (sto/stoc mar and
		 * sto/stoc dob, 1 byte per bit) plus one nopf per cell, and a single ld 0 up front.
		 * The order is chosen by a deterministic integer search (no floating point, fixed
		 * seed), so the same source always assembles to the same bytes; it is a heuristic,
		 * not proven optimal.
		 *
		 * Requirements/effects: IEN and OEN must be 1 (after setup); writes the CURRENT RAM
		 * page; clobbers RR (left 1), mar and dob. Addresses must be distinct. The expansion
		 * contains only native instructions, so its size never depends on later labels.
		 */
		private static uint BitRev8(uint x) {
			uint r = 0;
			for(int i = 0; i < 8; i++) if((x & (1u << i)) != 0) r |= 0x80u >> i;
			return r;
		}
		
		//Fewest bits k to shift into an 8-bit shift register holding p so that it holds t.
		private static int ShiftBits(uint p, uint t) {
			for(int k = 0; k < 8; k++) if((p & (0xFFu >> k)) == (t >> k)) return k;
			return 8;
		}
		
		private static bool ParseConst(string s, Dictionary<string, uint> symbolTable, out uint val) {
			if(!s.StartsWith("'")) s = s.ToLower();
			return ParseInstrArg(s, symbolTable, out val);
		}
		
		private static List<string> ExpandRset(string argText, Dictionary<string, uint> symbolTable, int lineNum) {
			//Split at top-level commas (not inside "strings" or 'c' literals).
			List<string> items = new List<string>();
			StringBuilder cur = new StringBuilder();
			bool inStr = false;
			for(int p = 0; p < argText.Length; p++) {
				char ch = argText[p];
				if(inStr) {
					cur.Append(ch);
					if(ch == '\\' && p + 1 < argText.Length) cur.Append(argText[++p]);
					else if(ch == '"') inStr = false;
				}else if(ch == '"') {
					inStr = true;
					cur.Append(ch);
				}else if(ch == '\'' && p + 2 < argText.Length && argText[p + 2] == '\'') {
					cur.Append(argText, p, 3);
					p += 2;
				}else if(ch == ',') {
					items.Add(cur.ToString().Trim());
					cur.Clear();
				}else cur.Append(ch);
			}
			if(inStr) {
				Console.WriteLine($"Error on line {lineNum}: rset: unterminated string.");
				return null;
			}
			items.Add(cur.ToString().Trim());
			
			List<uint> addrs = new List<uint>();
			List<uint> vals = new List<uint>();
			HashSet<uint> seen = new HashSet<uint>();
			foreach(string item in items) {
				int eq = item.IndexOf('=');
				if(eq <= 0 || eq == item.Length - 1) {
					Console.WriteLine($"Error on line {lineNum}: rset: expected <addr>=<value>, got \"{item}\".");
					return null;
				}
				uint addr;
				if(!ParseConst(item.Substring(0, eq).Trim(), symbolTable, out addr) || addr > 255) {
					Console.WriteLine($"Error on line {lineNum}: rset: bad address \"{item.Substring(0, eq).Trim()}\" (need 0..255).");
					return null;
				}
				string v = item.Substring(eq + 1).Trim();
				List<uint> bytes = new List<uint>();
				if(v.StartsWith("\"")) {
					if(v.Length < 2 || !v.EndsWith("\"")) {
						Console.WriteLine($"Error on line {lineNum}: rset: text after the closing quote of a string.");
						return null;
					}
					for(int p = 1; p < v.Length - 1; p++) {
						char ch = v[p];
						if(ch == '"') {
							Console.WriteLine($"Error on line {lineNum}: rset: unescaped quote inside a string (use \\\").");
							return null;
						}
						if(ch != '\\') {
							if(ch > 255) {
								Console.WriteLine($"Error on line {lineNum}: rset: character outside 0..255 in a string.");
								return null;
							}
							bytes.Add(ch);
							continue;
						}
						if(++p >= v.Length - 1) {
							Console.WriteLine($"Error on line {lineNum}: rset: dangling backslash in a string.");
							return null;
						}
						char e = v[p];
						if(e == 'r') bytes.Add(13);
						else if(e == 'n') bytes.Add(10);
						else if(e == 't') bytes.Add(9);
						else if(e == '0') bytes.Add(0);
						else if(e == '"' || e == '\\') bytes.Add(e);
						else if(e == 'x' && p + 2 < v.Length) {
							uint h;
							if(!uint.TryParse(v.Substring(p + 1, 2), System.Globalization.NumberStyles.HexNumber, null, out h)) {
								Console.WriteLine($"Error on line {lineNum}: rset: bad \\x escape in a string.");
								return null;
							}
							bytes.Add(h);
							p += 2;
						}else {
							Console.WriteLine($"Error on line {lineNum}: rset: unknown escape \\{e} in a string.");
							return null;
						}
					}
				}else {
					uint val;
					if(!ParseConst(v, symbolTable, out val) || val > 255) {
						Console.WriteLine($"Error on line {lineNum}: rset: bad value \"{v}\" (need 0..255 or a \"string\").");
						return null;
					}
					bytes.Add(val);
				}
				for(int b = 0; b < bytes.Count; b++) {
					uint a = addr + (uint)b;
					if(a > 255) {
						Console.WriteLine($"Error on line {lineNum}: rset: string runs past address 255.");
						return null;
					}
					if(!seen.Add(a)) {
						Console.WriteLine($"Error on line {lineNum}: rset: address {a} given more than once.");
						return null;
					}
					addrs.Add(a);
					vals.Add(bytes[b]);
				}
			}
			int n = addrs.Count;
			if(n == 0) {
				Console.WriteLine($"Error on line {lineNum}: rset: nothing to store.");
				return null;
			}
			
			//Physical shift-register contents: the first bit shifted in ends up in the top stage, so bit-reversed.
			uint[] pa = new uint[n];
			uint[] pv = new uint[n];
			for(int k = 0; k < n; k++) {
				pa[k] = BitRev8(addrs[k]);
				pv[k] = BitRev8(vals[k]);
			}
			int[,] c = new int[n, n];
			for(int a = 0; a < n; a++) for(int b = 0; b < n; b++) c[a, b] = ShiftBits(pa[a], pa[b]) + ShiftBits(pv[a], pv[b]) + 1;
			int[] order = OrderStores(c, n);
			
			List<string> res = new List<string>();
			res.Add("ld 0"); //RR = 1: sto writes a 1, stoc a 0
			uint curA = 0, curV = 0;
			for(int k = 0; k < n; k++) {
				int idx = order[k];
				int ka = k == 0 ? 8 : ShiftBits(curA, pa[idx]);
				int kv = k == 0 ? 8 : ShiftBits(curV, pv[idx]);
				for(int b = ka - 1; b >= 0; b--) res.Add(((pa[idx] >> b) & 1) != 0 ? "sto mar" : "stoc mar");
				for(int b = kv - 1; b >= 0; b--) res.Add(((pv[idx] >> b) & 1) != 0 ? "sto dob" : "stoc dob");
				res.Add("nopf");
				curA = pa[idx];
				curV = pv[idx];
			}
			Console.WriteLine($"rset (line {lineNum}): {n} cells in {res.Count} bytes (ldmi would need {18 * n}).");
			return res;
		}
		
		private static int PathCost(int[,] c, int[] o) {
			int t = 0;
			for(int i = 0; i + 1 < o.Length; i++) t += c[o[i], o[i + 1]];
			return t;
		}
		
		//Cheapest-found visiting order: threshold accepting with a fixed-seed integer PRNG, then a greedy polish.
		private static int[] OrderStores(int[,] c, int n) {
			int[] best = new int[n];
			for(int i = 0; i < n; i++) best[i] = i;
			if(n < 3) return best;
			int bestCost = PathCost(c, best);
			uint rng = 0x2545F491;
			int iters = 20000 + 2500 * n;
			for(int restart = 0; restart < 8; restart++) {
				int[] o = new int[n];
				for(int i = 0; i < n; i++) o[i] = i;
				for(int i = n - 1; i > 0 && restart > 0; i--) { //Fisher-Yates, skipped for the first (identity) start
					rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5;
					int j = (int)(rng % (uint)(i + 1));
					int t = o[i]; o[i] = o[j]; o[j] = t;
				}
				int curCost = PathCost(c, o);
				for(int it = 0; it < iters; it++) {
					int thr = (int)((long)3 * (iters - it) / iters);
					rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5;
					int a = (int)(rng % (uint)n);
					rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5;
					int b = (int)(rng % (uint)n);
					if(a == b) continue;
					int[] nw = (int[])o.Clone();
					if((rng & 0x100) != 0) { int t = nw[a]; nw[a] = nw[b]; nw[b] = t; }
					else { int t = nw[a]; if(a < b) Array.Copy(nw, a + 1, nw, a, b - a); else Array.Copy(nw, b, nw, b + 1, a - b); nw[b] = t; }
					int nc = PathCost(c, nw);
					if(nc <= curCost + thr) { o = nw; curCost = nc; }
					if(curCost < bestCost) { bestCost = curCost; best = (int[])o.Clone(); }
				}
			}
			//Polish: repeat the best single swap/insertion moves until none improves.
			bool improved = true;
			while(improved) {
				improved = false;
				for(int a = 0; a < n; a++) for(int b = 0; b < n; b++) {
					if(a == b) continue;
					int[] nw = (int[])best.Clone();
					int t = nw[a];
					if(a < b) Array.Copy(nw, a + 1, nw, a, b - a); else Array.Copy(nw, b, nw, b + 1, a - b);
					nw[b] = t;
					int nc = PathCost(c, nw);
					if(nc < bestCost) { best = nw; bestCost = nc; improved = true; }
				}
			}
			return best;
		}
		
		public void Assemble(string source) {
			string[] linesIn = File.ReadAllLines(source);
			//Remove comments
			for(int i = 0; i < linesIn.Length; i++) {
				if(linesIn[i].IndexOf(';') >= 0) linesIn[i] = linesIn[i].Substring(0, linesIn[i].IndexOf(';'));
				linesIn[i] = linesIn[i].TrimEnd();
				linesIn[i] = Regex.Replace(linesIn[i], @"\s+", " ");
			}
			List<CodeLine> lines = new List<CodeLine>();
			Dictionary<string, uint> symbolTable = new Dictionary<string, uint>();
			symbolTable.Add("dob", 2);
			symbolTable.Add("dia", 3);
			symbolTable.Add("dib", 4);
			symbolTable.Add("mar", 1);
			symbolTable.Add("dr", 0);
			symbolTable.Add("zf", 8);
			symbolTable.Add("cf", 9);
			Console.WriteLine("Pass 1");
			uint ptr = 0;
			for(int i = 0; i < linesIn.Length; i++) {
				string line = linesIn[i];
				if(string.IsNullOrEmpty(line)) continue;
				if(line.ToLower().Trim().Equals("end")) break;
				if(line.StartsWith('\t') || line.StartsWith(' ')) {
					//Instruction
					line = line.TrimStart();
					//rset directive: needs the original-case text (strings), so it is handled before ToLower().
					if(line.StartsWith("rset ", StringComparison.OrdinalIgnoreCase) || line.Equals("rset", StringComparison.OrdinalIgnoreCase)) {
						List<string> generated = ExpandRset(line.Substring(4).Trim(), symbolTable, i + 1);
						if(generated == null) return;
						foreach(string g in generated) AddInstruction(lines, ref ptr, g, i + 1);
						continue;
					}
					line = line.ToLower();
					AddInstruction(lines, ref ptr, line, i + 1);
				}else {
					line = line.ToLower();
					//Label or equ
					string name;
					uint val;
					if(line.IndexOf(' ') > 0) {
						string[] s = line.Split(new char[0], StringSplitOptions.RemoveEmptyEntries);
						if(s.Length != 3 || !(s[1].Equals("equ"))) {
							Console.WriteLine($"Error on line {i + 1}: Not an instruction, label or symbol definition.");
							return;
						}
						name = s[0];
						if(!ParseInstrArg(s[2], symbolTable, out val)) {
							Console.WriteLine($"Error on line {i + 1}: Parse error on symbol value: not a number.");
							return;
						}
					}else if(line.EndsWith(':')) {
						line = line.Substring(0, line.Length - 1);
						if(line.Contains(' ') || line.Contains('\t') || line.Length == 0) {
							Console.WriteLine($"Error on line {i + 1}: Label name cannot contain spaces or be empty.");
							return;
						}
						name = line;
						val = ptr;
					}else {
						Console.WriteLine($"Error on line {i + 1}: Not an instruction, label or symbol definition.");
						return;
					}
					foreach(char c in invalidLabelSymbols) {
						if(name.Contains(c)) {
							Console.WriteLine($"Error on line {i + 1}: Forbidden character '{c}' in label/symbol name.");
							return;
						}
					}
					foreach(string s in invalidLabelStarts) {
						if(name.StartsWith(s)) {
							Console.WriteLine($"Error on line {i + 1}: Forbidden label/symbol name.");
							return;
						}
					}
					if(IsReservedSymbol(name)) {
							Console.WriteLine($"Error on line {i + 1}: Reserved label/symbol name.");
							return;
					}
					if(symbolTable.ContainsKey(name)) {
						Console.WriteLine($"Error on line {i + 1}: Redefinition of symbol {name}");
						return;
					}
					symbolTable.Add(name, val);
				}
			}
			
			Console.WriteLine("Pass 2");
			bool hadMacros = true;
			while(hadMacros) {
				hadMacros = false;
				for(int i = 0; i < lines.Count; i++) {
					string line = lines[i].line;
					bool hasMatch = false;
					foreach(Macro m in macros) {
						if(m.Matches(line)) {
							hasMatch = true;
							string[] parts = line.Split(new char[0], StringSplitOptions.RemoveEmptyEntries);
							string[] res = null;
							if(parts.Length == 2) {
								parts = parts[1].Split(",");
								string[] sargs = new string[parts.Length];
								for(int j = 0; j < sargs.Length; j++) {
									if(IsReservedSymbol(parts[j])) sargs[j] = parts[j];
									else {
										uint ival;
										if(!ParseInstrArg(parts[j], symbolTable, out ival)) {
											Console.WriteLine($"Error on line {lines[i].lineNum}: Invalid expression \"{parts[j]}\".");
											return;
										}
										sargs[j] = ival.ToString();
									}
								}
								res = m.Resolve(sargs, lines[i].nextAddress);
							}else {
								res = m.Resolve(new string[0], lines[i].nextAddress);
							}
							if(res == null) {
								Console.WriteLine($"Error on line {lines[i].lineNum}: Error expanding macro.");
								return;
							}
							for(int j = 0; j < res.Length; j++) {
								CodeLine l = new CodeLine(res[j], lines[i].lineNum);
								if(j == 0) lines[i] = l;
								else {
									i++;
									lines.Insert(i, l);
								}
							}
							break;
						}
					}
					if(hasMatch) {
						hadMacros = true;
						continue;
					}
					lines[i] = new CodeLine(line, lines[i].lineNum);
				}
			}
			
			Console.WriteLine("Pass 3");
			//Parse built-in macro instructions
			for(int i = 0; i < lines.Count; i++) {
				string line = lines[i].line;
				if(string.IsNullOrEmpty(line)) continue;
				string[] parts = line.Split(new char[0], StringSplitOptions.RemoveEmptyEntries);
				if(parts[0].Equals("ldi") && parts.Length == 2) {
					parts = parts[1].Split(",");
					if(string.Equals(parts[0], "rr", StringComparison.OrdinalIgnoreCase)) {
						if(parts.Length != 2) {
							Console.WriteLine($"Error on line {lines[i].lineNum}: Expected exactly one argument to instruction");
							return;
						}
						uint val;
						if(!ParseInstrArg(parts[1], symbolTable, out val)) {
							Console.WriteLine($"Error on line {lines[i].lineNum}: Invalid expression \"{parts[1]}\".");
							return;
						}
						if(val == 0) line = "ldc 0";
						else if(val == 1) line = "ld 0";
						else {
							Console.WriteLine($"Error on line {lines[i].lineNum}: Instruction argument does not resolve to 0 or 1.");
							return;
						}
					}
				}else if(parts[0].Equals("sti")) {
					if(parts.Length != 2) {
						Console.WriteLine($"Error on line {lines[i].lineNum}: Expected exactly two arguments to instruction 'sti'");
						return;
					}
					parts = parts[1].Split(",");
					uint val;
					if(!ParseInstrArg(parts[0], symbolTable, out val)) {
						Console.WriteLine($"Error on line {lines[i].lineNum}: Invalid expression \"{parts[0]}\".");
						return;
					}
					if(val == 0) line = $"stoc {parts[1]}";
					else if(val == 1) line = $"sto {parts[1]}";
					else {
						Console.WriteLine($"Error on line {lines[i].lineNum}: First instruction argument does not resolve to 0 or 1.");
						return;
					}
				}
				lines[i] = new CodeLine(line, lines[i].lineNum);
			}
			
			string outputFilenamePre = "";
			string[] partsf = source.Split('.');
			for(int i = 0; i < partsf.Length - 1; i++) {
				outputFilenamePre = $"{outputFilenamePre}{(i == 0 ? "" : ".")}{partsf[i]}";
			}
			
			Console.WriteLine("Pass 4");
			//Actually assemble the code
			StreamWriter sw = new StreamWriter($"{outputFilenamePre}.lst");
			foreach(KeyValuePair<string, uint> entry in symbolTable) {
				sw.WriteLine($"equ\t{entry.Key}\t\t{entry.Value}\t\t0x{entry.Value.ToString("X4")}");
			}
			sw.WriteLine(" ");
			sw.Flush();
			
			uint[] outputData = new uint[65535];
			ptr = 0;
			for(int i = 0; i < lines.Count; i++) {
				string line = lines[i].line;
				uint instr = 0;
				uint arg = 0;
				string[] parts = line.Split(new char[0], StringSplitOptions.RemoveEmptyEntries);
				if(parts.Length > 2) {
					Console.WriteLine($"Error on line {lines[i].lineNum}: Expected no more than two arguments to instruction");
					return;
				}
				if(parts.Length == 2) {
					if(!ParseInstrArg(parts[1], symbolTable, out arg)) {
						Console.WriteLine($"Error on line {lines[i].lineNum}: Invalid expression \"{parts[1]}\".");
						return;
					}
					if(arg > 15) {
						Console.WriteLine($"Error on line {lines[i].lineNum}: Value overflow in expression \"{parts[1]}\" ({arg}).");
						return;
					}
				}
				if(parts[0].Equals("nopo")) instr = 0;
				else if(parts[0].Equals("ld")) instr = 1;
				else if(parts[0].Equals("ldc")) instr = 2;
				else if(parts[0].Equals("and")) instr = 3;
				else if(parts[0].Equals("andc")) instr = 4;
				else if(parts[0].Equals("or")) instr = 5;
				else if(parts[0].Equals("orc")) instr = 6;
				else if(parts[0].Equals("xnor")) instr = 7;
				else if(parts[0].Equals("sto")) instr = 8;
				else if(parts[0].Equals("stoc")) instr = 9;
				else if(parts[0].Equals("ien")) instr = 10;
				else if(parts[0].Equals("oen")) instr = 11;
				else if(parts[0].Equals("jmp")) instr = 12;
				else if(parts[0].Equals("rtn")) instr = 13;
				else if(parts[0].Equals("skz")) instr = 14;
				else if(parts[0].Equals("nopf")) instr = 15;
				else {
					Console.WriteLine($"Error on line {lines[i].lineNum}: Invalid instruction \"{parts[0]}\".");
					return;
				}
				
				outputData[ptr] = (arg << 4) | instr;
				ptr++;
				if(ptr > 65535) {
					Console.WriteLine($"Error on line {lines[i].lineNum}: Out of space!");
					return;
				}
				
				sw.Write($"{outputData[ptr-1].ToString("X2")}\t\t{parts[0]}");
				if(parts.Length == 2) {
					sw.WriteLine($"\t{arg}");
				}else sw.WriteLine();
			}
			sw.Close();

			string outputFilename = $"{outputFilenamePre}.bin";
			byte[] outputDataBytes = new byte[ptr];
			for(int i = 0; i < ptr; i++) {
				outputDataBytes[i] = (byte)outputData[i];
			}
			File.WriteAllBytes(outputFilename, outputDataBytes);
			
			sw = new StreamWriter($"{outputFilenamePre}.txt");
			for(int i = 0; i < ptr; i++) {
				sw.WriteLine(outputDataBytes[i].ToString("X2"));
			}
			sw.WriteLine(" ");
			sw.Flush();
			sw.Close();
		}
		
		static void Main(string[] args) {
			if(args.Length < 1) {
				Console.WriteLine("Error: Must specify an input file");
				Environment.Exit(1);
				return;
			}
			MC14500ASM asm = new MC14500ASM();
			asm.Assemble(args[0]);
		}
	}
}
