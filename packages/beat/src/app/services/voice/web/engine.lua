-- sherpa-onnx in a browser. There is a build of it for Node.js, which has all of it in one file, and only asks for a few
-- functions of Node to read files. Here they read what the browser keeps for the plugin.
local engine = {}

-- Where the browser keeps it.
engine.CACHE = "beat-voice-2"

engine.SOURCE = [==[(() => {
	if (self.beatVoice) return self.beatVoice;
	const files = new Map(), open = new Map();
	let next = 10, engine = null;
	const clean = (path) => "/" + String(path).split("/").filter((part) => part && part != ".").join("/");
	const missing = (path) => Object.assign(new Error("ENOENT: " + path), { code: "ENOENT", errno: -2 });
	const isFolder = (path) => [...files.keys()].some((name) => name.startsWith(path == "/" ? path : path + "/"));
	const stat = (path) => {
		const name = clean(path), file = files.get(name);
		if (!file && !isFolder(name)) throw missing(path);
		const date = new Date(0), size = file ? file.length : 0;
		return {
			dev: 1, ino: 1, mode: file ? 0o100444 : 0o40555, nlink: 1, uid: 0, gid: 0, rdev: 0, size, blksize: 4096, blocks: Math.ceil(size / 512),
			atime: date, mtime: date, ctime: date, atimeMs: 0, mtimeMs: 0, ctimeMs: 0, isFile: () => !!file, isDirectory: () => !file,
			isSymbolicLink: () => false, isCharacterDevice: () => false, isBlockDevice: () => false, isFIFO: () => false, isSocket: () => false
		};
	};
	const text = new TextDecoder();
	const constants = { O_RDONLY: 0, O_WRONLY: 1, O_RDWR: 2, O_CREAT: 64, O_EXCL: 128, O_NOCTTY: 256, O_TRUNC: 512, O_APPEND: 1024, O_SYNC: 1052672, O_NOFOLLOW: 131072, O_DIRECTORY: 65536 };
	const fs = {
		constants, statSync: stat, lstatSync: stat, realpathSync: clean,
		fstatSync: (fd) => stat(open.get(fd)?.name ?? "/"),
		openSync: (path) => {
			const name = clean(path);
			if (!files.has(name)) { stat(name); }
			open.set(next, { name, at: 0 });
			return next++;
		},
		closeSync: (fd) => { open.delete(fd); },
		readSync: (fd, buffer, offset, length, position) => {
			const file = open.get(fd), data = files.get(file.name), at = position ?? file.at;
			const part = data.subarray(at, at + length);
			new Uint8Array(buffer.buffer, buffer.byteOffset, buffer.byteLength).set(part, offset);
			if (position == null) file.at += part.length;
			return part.length;
		},
		readFileSync: (path) => { const data = files.get(clean(path)); if (!data) throw missing(path); return data; },
		readdirSync: (path) => {
			const from = clean(path) == "/" ? "/" : clean(path) + "/";
			return [...new Set([...files.keys()].filter((name) => name.startsWith(from)).map((name) => name.slice(from.length).split("/")[0]))];
		},
		writeSync: (fd, buffer, offset, length) => {
			console.debug(text.decode(new Uint8Array(buffer.buffer, buffer.byteOffset + (offset ?? 0), length ?? buffer.byteLength)));
			return length ?? buffer.byteLength;
		}
	};
	const parts = (path) => { const name = String(path), at = name.lastIndexOf("/"); return at < 0 ? [".", name] : [name.slice(0, at) || "/", name.slice(at + 1)]; };
	const paths = {
		dirname: (path) => parts(path)[0], basename: (path) => parts(path)[1], isAbsolute: (path) => String(path)[0] == "/",
		normalize: clean, join: (...all) => clean(all.join("/")), resolve: (...all) => clean(all.join("/")), sep: "/"
	};
	paths.posix = paths;
	const process = {
		versions: { node: "20.0.0" }, version: "v20.0.0", type: "worker", argv: ["node", "/engine"], platform: "linux", env: {}, exitCode: 0,
		on: () => {}, cwd: () => "/", exit: (code) => { throw new Error("the speech engine stopped: " + code); }, binding: () => ({ fs: constants, constants: { fs: constants } }),
		stdout: { fd: 1, isTTY: false }, stderr: { fd: 2, isTTY: false }, stdin: { fd: 0 }
	};
	const crypto = { randomFillSync: (view) => self.crypto.getRandomValues(view), webcrypto: self.crypto };
	const require = (name) => ({ fs, path: paths, crypto, url: { pathToFileURL: (path) => ({ href: path }) }, os: { cpus: () => [1] }, util: { TextDecoder } })[name.replace("node:", "")];
	const run = (name) => {
		const module = { exports: {} };
		new Function("module", "exports", "require", "process", "__filename", "__dirname", "globalThis", text.decode(files.get(name)))(
			module, module.exports, require, process, name, "/engine", new Proxy(self, { get: (target, key) => key == "process" ? process : key == "WorkerGlobalScope" ? undefined : Reflect.get(target, key, target) }));
		return module.exports;
	};

	const read = async (cache, name) => {
		if (files.has("/" + name)) return;
		const response = await (await caches.open(cache)).match("https://beat.voice/" + name);
		if (!response) throw new Error(name + " is not downloaded");
		files.set("/" + name, new Uint8Array(await response.arrayBuffer()));
	};
	const list = async (cache, folder) => (await (await caches.open(cache)).keys()).map((key) => new URL(key.url).pathname.slice(1)).filter((name) => name.startsWith(folder + "/"));

	const api = {
		// Everything a model needs into memory, and the engine before that.
		load: async (cache, folder) => {
			if (!engine) {
				for (const name of await list(cache, "engine")) await read(cache, name);
				const module = { wasmBinary: files.get("/engine/sherpa-onnx-wasm-nodejs.wasm") };
				await run("/engine/sherpa-onnx-wasm-nodejs.js")(module);
				engine = { module, asr: run("/engine/sherpa-onnx-asr.js"), kws: run("/engine/sherpa-onnx-kws.js"), tts: run("/engine/sherpa-onnx-tts.js") };
				files.delete("/engine/sherpa-onnx-wasm-nodejs.wasm");
			}
			for (const name of await list(cache, folder)) await read(cache, name);
		},
		// The engine has its own copy by now.
		forget: (folder) => { for (const name of [...files.keys()]) if (name.startsWith("/" + folder + "/") && files.get(name).length > 1e6) files.delete(name); },
		text: (name) => text.decode(files.get("/" + name)),
		model: (folder) => ({
			transducer: { encoder: `/${folder}/encoder.onnx`, decoder: `/${folder}/decoder.onnx`, joiner: `/${folder}/joiner.onnx` },
			tokens: `/${folder}/tokens.txt`, provider: "cpu", numThreads: 1, debug: 0, modelType: "", modelingUnit: "", bpeVocab: ""
		}),
		recognizer: (folder) => {
			const recognizer = engine.asr.createOnlineRecognizer(engine.module, {
				featConfig: { sampleRate: 16000, featureDim: 80 }, modelConfig: api.model(folder), decodingMethod: "modified_beam_search", maxActivePaths: 4,
				enableEndpoint: 1, rule1MinTrailingSilence: 6, rule2MinTrailingSilence: 0.8, rule3MinUtteranceLength: 12
			});
			if (!recognizer.handle) return null;
			let stream = null;
			return {
				start: () => { stream?.free(); stream = recognizer.createStream(); },
				hear: (samples) => { stream.acceptWaveform(16000, samples); while (recognizer.isReady(stream)) recognizer.decode(stream); },
				// Only the words that start later than `from`. A piece with a space in front starts a word.
				text: (from) => {
					const result = recognizer.getResult(stream);
					if (from < 0 || !result.timestamps) return result.text;
					const at = result.tokens.findIndex((piece, index) => result.timestamps[index] > from && piece[0] == " ");
					return at < 0 ? "" : result.tokens.slice(at).join("").slice(1);
				},
				isEnd: () => recognizer.isEndpoint(stream),
				close: () => { stream?.free(); recognizer.free(); }
			};
		},
		spotter: (keywords, score, threshold) => {
			const spotter = engine.kws.createKws(engine.module, {
				featConfig: { samplingRate: 16000, featureDim: 80 }, modelConfig: api.model("speech"), maxActivePaths: 4, numTrailingBlanks: 1,
				keywordsScore: score, keywordsThreshold: threshold, keywords
			});
			if (!spotter.handle) return null;
			const stream = spotter.createStream();
			return {
				hear: (samples) => {
					let isHeard = false;
					stream.acceptWaveform(16000, samples);
					while (spotter.isReady(stream)) {
						spotter.decode(stream);
						if (spotter.getResult(stream).keyword) { isHeard = true; spotter.reset(stream); }
					}
					return isHeard;
				},
				close: () => { stream.free(); spotter.free(); }
			};
		},
		speaker: () => {
			const speaker = engine.tts.createOfflineTts(engine.module, {
				offlineTtsModelConfig: {
					offlineTtsKittenModelConfig: { model: "/speak/model.onnx", voices: "/speak/voices.bin", tokens: "/speak/tokens.txt", dataDir: "/speak/espeak-ng-data", lengthScale: 1 },
					numThreads: 1, debug: 0, provider: "cpu"
				}, ruleFsts: "", ruleFars: "", maxNumSentences: 1, silenceScale: 0.2
			});
			if (!speaker.handle) return null;
			return { say: (text, sid, speed) => speaker.generate({ text, sid, speed }), close: () => speaker.free() };
		}
	};
	return self.beatVoice = api;
})()]==]

-- Into the cache of the browser, piece by piece. Only what is right stays there.
engine.INSTALL = [==[async (name, list, on) => {
	// What earlier versions of the plugin kept.
	await caches.delete("beat-voice-1");
	const cache = await caches.open(name), from = (file) => "https://beat.voice/" + file.file;
	for (const file of list) {
		// Of an archive, only what is in it stays, and it is all there if the last one is.
		const last = file.unpack ? { file: Object.values(file.unpack).sort().pop() } : file;
		if (await cache.match(from(last))) { on("progress", file.size); continue; }
		const response = await fetch(file.url);
		if (!response.ok) throw new Error(file.file + ": HTTP " + response.status);
		const bytes = new Uint8Array(file.size), reader = response.body.getReader();
		let at = 0;
		for (;;) {
			const { done, value } = await reader.read();
			if (done) break;
			if (at + value.length > bytes.length) throw new Error(file.file + " is larger than it should be");
			bytes.set(value, at);
			at += value.length;
			on("progress", value.length);
		}
		const sum = [...new Uint8Array(await crypto.subtle.digest("SHA-256", bytes))].map((byte) => byte.toString(16).padStart(2, "0")).join("");
		if (at != bytes.length || sum != file.sha256) throw new Error("The download of " + file.file + " is damaged. Try it again");
		if (!file.unpack) { await cache.put(from(file), new Response(bytes)); continue; }
		const tar = new Uint8Array(await new Response(new Blob([bytes]).stream().pipeThrough(new DecompressionStream("gzip"))).arrayBuffer());
		const text = (at, length) => new TextDecoder().decode(tar.subarray(at, at + length)).split("\0")[0].trim(), found = new Map();
		for (let at = 0; at + 512 <= tar.length && tar[at];) {
			const size = parseInt(text(at + 124, 12), 8), name = file.unpack[text(at, 100)];
			if (name) found.set(name, tar.slice(at + 512, at + 512 + size));
			at += 512 + Math.ceil(size / 512) * 512;
		}
		for (const name of Object.values(file.unpack).sort()) {
			if (!found.has(name)) throw new Error(name + " is not in " + file.file);
			await cache.put(from({ file: name }), new Response(found.get(name)));
		}
	}
}]==]

return engine
