// Host for Axiom-generated WebAssembly. No filesystem, network, WASI,
// or access to the module's memory. Reuse a compiled module, start a
// fresh instance per request. All inputs come from one caller snapshot.
const encode = new TextEncoder();
const decode = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true });

function bytes(value) {
    if (value instanceof Uint8Array) return new Uint8Array(value);
    if (typeof value !== 'string' || /[\uD800-\uDFFF]/u.test(value)) {
        throw new TypeError('Expected UTF-8 bytes or a string of Unicode scalar values');
    }
    return encode.encode(value);
}

function relative(path) {
    return typeof path === 'string' && !/[\\:\0]/.test(path) &&
        path.split('/').every(s => s && s !== '.' && s !== '..');
}

export function runAxiom(module, args = [], files = new Map(), stdin = '', { limit = 64 << 20, throwTraps = false } = {}) {
    if (!Number.isSafeInteger(limit) || limit < 1 || limit > (64 << 20)) throw new RangeError('Invalid output bound');
    const names = ['axiomc', ...args];
    const argv = names.map(s => {
        if (typeof s !== 'string' || s.includes('\0')) throw new TypeError('Invalid argument');
        return bytes(s);
    });
    const sources = new Map(), directories = new Set();
    const supplied = new Set();
    for (const [path, text] of files) {
        if (!relative(path) || /[\uD800-\uDFFF]/u.test(path) || supplied.has(path)) {
            throw new TypeError('Invalid or duplicate buffer path');
        }
        supplied.add(path);
        if (text === null) directories.add(path);
        else sources.set(path, bytes(text));
        for (let i = path.indexOf('/'); i >= 0; i = path.indexOf('/', i + 1)) directories.add(path.slice(0, i));
    }
    for (const folder of directories) {
        if (sources.has(folder)) throw new TypeError('A buffer cannot also be a directory');
    }

    let input = bytes(stdin), offset = 0;
    let output = new Uint8Array(Math.min(4096, limit)), length = 0;
    const key = new Uint8Array(4095);
    let size = 0;
    const finished = {};
    let status = 0;
    function select(path) {
        if (!sources.has(path)) return 0n;
        input = sources.get(path);
        offset = 0;
        return 1n;
    }
    function append(byte) {
        if (length === output.length) {
            if (length >= limit) throw new RangeError(limit === (64 << 20) ? 'Output exceeds 64 MiB' : 'Output exceeds ' + limit + ' bytes');
            const grown = new Uint8Array(Math.min(length * 2, limit));
            grown.set(output);
            output = grown;
        }
        output[length++] = byte;
    }
    function exit(code) {
        status = Number(BigInt.asUintN(8, code));
        throw finished;
    }
    const axiom = {
        read() { return offset < input.length ? BigInt(input[offset++]) : -1n; },
        write(byte) { append(Number(byte)); return 0n; },
        exit,
        decimal(value) {
            const s = String(value);
            for (let i = 0; i < s.length; i++) append(s.charCodeAt(i));
            return 0n;
        },
        argument(index, pos) {
            const arg = argv[Number(index)];
            if (!arg) return -2n;
            return pos >= 0n && pos < arg.length ? BigInt(arg[Number(pos)]) : -1n;
        },
        input(index) {
            if (index <= 0n || !select(names[Number(index)])) exit(66n);
            return 0n;
        },
        path(byte) {
            if (byte === 0n) size = 0;
            else if (byte < 0n || byte > 255n || size === key.length) exit(70n);
            else key[size++] = Number(byte);
            return 0n;
        },
        workspace(index, directory) {
            if (index <= 0n || names[Number(index)] !== '.') return 0n;
            let path;
            try { path = decode.decode(key.subarray(0, size)); }
            catch { return 0n; }
            if (!relative(path)) return 0n;
            if (directory) return directories.has(path) ? 1n : 0n;
            return select(path);
        },
    };
    try {
        const instance = new WebAssembly.Instance(module, { axiom });
        status = Number(BigInt.asUintN(8, instance.exports.main(0n)));
    } catch (error) {
        if (!throwTraps && error instanceof WebAssembly.RuntimeError) status = 70;
        else if (error !== finished) throw error;
    }
    return { status, output: output.slice(0, length) };
}

// The editors can hold incomplete Unicode. Only an identifier, a
// delimiter or a space affects the scanner here. Replacing NUL or one
// lone unit by U+FFFD preserves its class and width. Always recover
// token text from the original buffer. An import can contain these
// units in its path, so defer that exceptional input to the full core.
// null means the request lies outside the bounded reader's domain.
export function createBufferReader(compile) {
    let module;
    return function read(action, text) {
        if (!['tokens', 'docrefs', 'imports', 'document', 'structure', 'anchors'].includes(action)) throw new TypeError('Unknown buffer query');
        const input = text.replace(/[\0\uD800-\uDFFF]/gu, '\uFFFD');
        if ((action === 'imports' || action === 'document' || action === 'structure' || action === 'anchors') && input !== text) return null;
        // The legacy bridge can preserve individual UTF-16 surrogate
        // escapes in a quoted path. The native reader requires scalars.
        if (action === 'anchors' && /\\u[dD][89a-fA-F]/.test(text)) return null;
        let result;
        try {
            module ??= compile();
            result = runAxiom(module, [action], [], input);
        } catch (error) {
            if (error instanceof RangeError && error.message === 'Output exceeds 64 MiB') return null;
            throw error;
        }
        const output = decode.decode(result.output);
        if (result.status === 1 && /^(outline at byte \d+: (source exceeds 1939996 bytes|bracket nesting exceeds 10000)|workspace limit exceeded, check incomplete)\n$/.test(output)) return null;
        if (action === 'structure' && result.status === 1) return null;
        if (action === 'document' && result.status === 1 && output.startsWith('{') && JSON.parse(output).complete === false) return null;
        if (result.status !== 0) throw new Error('Axiom buffer reader stopped with status ' + result.status);
        const report = JSON.parse(output);
        if ((action === 'document' || action === 'structure') && report.complete !== true) return null;
        if (action === 'tokens' && input !== text) {
            for (const token of report.tokens) token.text = text.slice(token.start, token.end);
        }
        return report;
    };
}

// The host translates file URIs to keys in one immutable virtual root.
// Unsupported inputs decline the entire snapshot before publication.
// No call can resolve a URI by opening it through the host filesystem.
function sourceKey(uri, root) {
    try {
        const url = new URL(uri);
        if (url.protocol !== 'file:' || url.host !== root.host || url.search || url.hash ||
            /%(?:2f|5c)/i.test(url.pathname)) return null;
        const prefix = decodeURIComponent(root.pathname).replace(/\/?$/, '/');
        const path = decodeURIComponent(url.pathname);
        const key = path.slice(prefix.length);
        return path.startsWith(prefix) && relative(key) ? key : null;
    } catch {
        return null;
    }
}

export function editorFindings(module, sources, folder = 'file:///', entry, directories = []) {
    const root = URL.canParse(folder) && new URL(folder);
    if (!root || root.protocol !== 'file:' || root.search || root.hash) return null;
    const files = new Map(), names = new Map(), entries = [], results = new Map();
    for (const { uri, text } of sources) {
        const path = sourceKey(uri, root);
        if (!path || files.has(path) || typeof text !== 'string' || /[\0\uD800-\uDFFF]/u.test(text) ||
            !/\.(?:ax|axiom|nao|mdx?|jsx)$/i.test(path) || /^axiom\.(?:ax|axiom)$/.test(path)) return null;
        files.set(path, text);
        names.set(path, uri);
        if (entry && entry !== uri) continue;
        if (/\.(?:ax|axiom|nao)$/i.test(path)) entries.push(path);
        results.set(uri, []);
    }
    if (!entries.length) return null;
    // A directory is positive evidence for a parent step, never a file
    // with an empty body. Apply the same root and collision checks.
    const continued = dir => ['.ax', '.axiom', '.nao'].some(ext => names.has(dir + ext));
    for (const uri of directories) {
        if (typeof uri !== 'string') return null;
        const path = sourceKey(uri.replace(/\/$/, ''), root);
        if (!path || files.has(path) || continued(path)) return null;
        files.set(path, null);
    }
    // Folder continuations and a file used as a directory require the
    // full project index. Never collapse two names into one virtual file.
    for (const path of files.keys()) {
        for (let p = path.indexOf('/'); p >= 0; p = path.indexOf('/', p + 1)) {
            const dir = path.slice(0, p);
            if (names.has(dir) || continued(dir)) return null;
        }
    }
    let result;
    try {
        result = runAxiom(module, ['check', '--json', '.', ...entries], files);
    } catch (error) {
        if (error instanceof RangeError && error.message === 'Output exceeds 64 MiB') return null;
        throw error;
    }
    if (![0, 1, 2, 66].includes(result.status)) throw new Error('Axiom check stopped with status ' + result.status);
    const report = JSON.parse(decode.decode(result.output));
    if (!report.complete || report.errors.length || report.requiresAnalysis !== false) return null;
    for (const { path, source, ...finding } of report.findings) {
        if (source !== 'original') return null;
        const uri = names.get(path);
        if (!uri && !path.startsWith('axiom:')) return null;
        if (uri && (finding.start < 0 || finding.start > finding.end || finding.end > files.get(path).length)) return null;
        results.get(uri)?.push(finding);
    }
    for (const items of results.values()) items.sort((a, b) => a.start - b.start || a.end - b.end);
    return results;
}

// The document query is atomic. No scope, import or token from a
// declined buffer may escape to navigation or to the workspace index.
// Only reconstruct shared token objects and attach host source identity.
function bufferDocument(read, input, mode) {
    const { uri, text, group } = input;
    const source = group == null ? { uri, text } : { uri, text, group };
    const model = { source, declarations: [], references: [], findings: [],
        tokens: [], comments: [], regions: [], imports: [] };
    if (mode !== 'plain') {
        let path = uri;
        try { path = new URL(uri).pathname; } catch { /* File name. */ }
        const suffix = mode ?? /\.(mdx?|jsx)$/i.exec(path)?.[1].toLowerCase();
        if (suffix) {
            model.document = { format: suffix === 'md' ? 'markdown' : suffix };
            model.regions.push({ start: 0, end: text.length, scope: [] });
            return model;
        }
    }
    const report = read('document', text);
    if (!report) return null;
    if (report.draft) model.draft = true;
    model.tokens = report.tokens;
    model.comments = report.comments;
    const tokens = new Map(model.tokens.map(token => [token.start, token]));
    for (const [kind, item] of report.items) {
        if (kind === 'declarations' || kind === 'references') {
            item.uri = uri;
            item.group = group ?? '';
            for (const field of ['annotation', 'value']) {
                if (item[field]) item[field] = item[field].map(start => {
                    const token = tokens.get(start);
                    if (!token) throw new Error('Unknown Axiom token offset ' + start);
                    return token;
                });
            }
        }
        model[kind].push(item);
    }
    return model;
}

// Only URL parsing, interning and the translation between opaque
// ordinals and the caller's objects happen in the host. Never use a
// path received from the compiler as a host filesystem path.
function editorUrl(uri) {
    try {
        const url = new URL(uri);
        const path = url.pathname;
        if (path.startsWith('/')) {
            url.pathname = path.split('/').map(part => {
                try { return encodeURIComponent(decodeURIComponent(part)); }
                catch { return part; }
            }).join('/');
        }
        return { path, key: url.href, url };
    } catch { return { path: uri, key: uri }; }
}

function editorNames(get, parse) {
    // Path classification depends only on the spelling and this
    // compiler build. Fill the table in batches, even for a cold file.
    const classified = new Map();
    function readPaths(paths) {
        const pending = [...new Set(paths.filter(p => !classified.has(p)))];
        if (!pending.length) return true;
        if (pending.some(p => typeof p !== 'string' || /[\0\uD800-\uDFFF]/u.test(p))) return false;
        const result = runAxiom(get(), ['links', ...pending]);
        if (result.status === 1) return false;
        if (result.status) throw new Error('Axiom path reader failed');
        const rows = JSON.parse(decode.decode(result.output));
        if (rows.length !== pending.length) throw new Error('Incomplete Axiom path report');
        if (classified.size + pending.length > 4096) classified.clear();
        pending.forEach((path, i) => classified.set(path, rows[i]));
        return true;
    }

    function address(model, item) {
        const path = item.specifier;
        if (path === undefined) return undefined;
        if (!classified.has(path) && !readPaths([path])) return null;
        const encoded = classified.get(path)[1];
        if (encoded === null) return undefined;
        try { return encoded.startsWith('axiom:') ? encoded : new URL(encoded, model.source.uri).href; }
        catch { return undefined; }
    }

    function scoped(model) {
        if (model.imports.length) return true;
        const path = editorUrl(model.source.uri).path;
        return readPaths([path]) ? classified.get(path)[0] : null;
    }

    function fileLinks(model) {
        if (!readPaths(model.imports.map(i => i.specifier).filter(s => s !== undefined))) return null;
        const links = [];
        for (const item of model.imports) {
            const uri = address(model, item);
            if (uri && item.specifierSpan) links.push({ ...item.specifierSpan, from: item.start, to: item.end, uri });
        }
        return links;
    }

    // The index uses the same IDs for token spellings and names. Send
    // values for alias targets, annotations only for requested owners.
    // An opaque token makes exactly the affected expression decline.
    function streams(words, declarations, finite, id) {
        if (!finite.length) { words.push(0, 0); return true; }
        const annotations = new Set(finite.filter(q => q.field === 'annotation').map(q => q.owner));
        const dict = new Map(), blocks = [];
        const kinds = { id: 1, number: 2, string: 3, symbol: 4, foreign: 5 };
        const opaque = { text: '', kind: 'opaque' };
        const withheld = new Map();
        function missing(kind) {
            if (!withheld.has(kind)) {
                const key = id(Symbol(kind));
                const category = kind === 'string' ? 7 : kind === 'foreign' ? 8 : 6;
                dict.set(key, [key, category, 0, '']);
                withheld.set(kind, key);
            }
            return withheld.get(kind);
        }
        function intern(token) {
            let { text, kind } = token;
            if (text.length > 4096 || /[\0\uD800-\uDFFF]/u.test(text)) return missing(kind);
            const key = id(text);
            if (!dict.has(key)) {
                const length = encode.encode(text).length;
                if (length > 4096) return missing(kind);
                dict.set(key, [key, kinds[kind] ?? 6, length, text]);
            }
            return key;
        }
        let size = 0;
        function add(n, field, tokens) {
            if (!tokens?.length) return;
            const body = [];
            if (tokens.length > 4096) body.push(intern(opaque));
            else {
                let end;
                for (const t of tokens) {
                    if (t.kind === 'newline') continue;
                    body.push(intern(t) + (end !== undefined && t.start !== end ? 65521 : 0));
                    end = t.end;
                }
            }
            size += body.length + 2;
            blocks.push([n, field, body]);
        }
        for (const [i, d] of declarations.entries()) {
            add(i + 1, 0, d.value);
            if (annotations.has(d)) add(i + 1, 1, d.annotation);
            if (size > 970000) return false;
        }
        words.push(dict.size);
        for (const entry of dict.values()) words.push(...entry);
        words.push(blocks.length);
        for (const [n, field, tokens] of blocks) words.push(n, field, tokens.length, ...tokens);
        return true;
    }

    // Two phases of one editor request may refer to a declaration in
    // an embedded library. Retain its identity for this snapshot only.
    const libraries = new WeakMap();
    function lookup(documents, queries) {
        if (!queries.length) return [];
        const rows = [], files = new Map(), keys = new Map();
        const id = word => {
            if (!keys.has(word)) keys.set(word, keys.size + 1);
            return keys.get(word);
        };
        function insert(model, library = false) {
            const { path, key, url } = editorUrl(model.source.uri);
            if (files.has(key) || rows.length === 16384) return false;
            const row = { n: rows.length + 1, model, path, url, library };
            rows.push(row);
            files.set(key, row);
            return true;
        }
        for (const model of documents) if (!insert(model)) return null;
        const paths = rows.flatMap(r => [r.path, ...r.model.imports.map(i => i.specifier).filter(p => p !== undefined)]);
        if (!readPaths(paths)) return null;
        const targets = new Map();
        const finite = queries.filter(q => q.owner);
        const version = finite.length ? 3 : queries.some(q => q.candidates || q.exports) ? 2 : 1;
        for (const row of rows) {
            const { model } = row;
            for (const item of model.imports) {
                const uri = address(model, item);
                if (uri === null) return null;
                if (!uri) continue;
                const key = editorUrl(uri).key;
                if (classified.get(item.specifier)[2]) {
                    if (!files.has(key)) {
                        if (!libraries.has(documents)) libraries.set(documents, new Map());
                        const held = libraries.get(documents);
                        let lib = held.get(key);
                        if (!lib || lib.source.group !== model.source.group) {
                            const source = runAxiom(get(), ['library', item.specifier]);
                            if (source.status) return null;
                            lib = parse({ uri, group: model.source.group, text: decode.decode(source.output) });
                            if (!lib) return null;
                            held.set(key, lib);
                        }
                        if (!insert(lib, true)) return null;
                    }
                    files.get(key).library = true;
                }
                targets.set(item, key);
            }
        }
        const words = [version, rows.length], declarations = [], folders = [], bindings = [];
        const ordinal = (item, force) => force || item.complete ? files.get(targets.get(item))?.n ?? 0 : 0;
        for (const { model, library } of rows) {
            const own = scoped(model);
            if (own === null) return null;
            words.push(model.draft ? 3 : model.document ? 4 : library ? 5 : own ? 2 : 1, id(model.source.group ?? ''));
        }
        const sizeAt = words.length;
        words.push(0);
        for (const {n, model, path, url} of rows) {
            for (const decl of model.declarations) {
                if (decl.path.length > 512) return null;
                declarations.push(decl);
                words.push(n, decl.path.length, ...decl.path.map(id));
            }
            // Supply possible owner addresses in suffix order. Axiom
            // checks the direct declaration and group, then projects
            // members while preserving the original source ordinal.
            const folder = path.slice(0, Math.max(0, path.lastIndexOf('/')));
            const leaf = folder.slice(folder.lastIndexOf('/') + 1);
            if (url && folder.startsWith('/') && leaf) {
                const owners = ['.axiom', '.ax', '.nao'].map(ext => {
                    const owner = new URL(url.href);
                    owner.search = owner.hash = '';
                    owner.pathname = folder + ext;
                    return files.get(editorUrl(owner.href).key)?.n ?? 0;
                });
                if (owners.some(Boolean)) {
                    try { folders.push([n, id(decodeURIComponent(leaf)), ...owners]); }
                    catch { return null; }
                }
            }
            for (const item of model.imports) {
                if (item.scope.length) continue;
                for (const b of item.bindings) {
                    const binding = [n, id(b.local), ordinal(item)];
                    if (b.kind === 'named') binding.push(1, id(b.imported));
                    else binding.push(b.kind === 'namespace' ? 2 : 3);
                    bindings.push(binding);
                }
            }
        }
        words[sizeAt] = declarations.length;
        for (const records of [folders, bindings]) {
            words.push(records.length);
            for (const record of records) words.push(...record);
        }
        const indices = finite.length ? new Map(declarations.map((d, i) => [d, i + 1])) : null;
        if (version >= 2 && !streams(words, declarations, finite, id)) return null;
        words.push(queries.length);
        for (const query of queries) {
            const row = files.get(editorUrl(query.uri).key);
            if (!row) return null;
            if (query.item) {
                if (!row.model.imports.includes(query.item)) return null;
                words.push(row.n, query.exports ? 6 : 2, ordinal(query.item, query.exports));
                continue;
            }
            if (query.owner) {
                const index = indices.get(query.owner);
                if (!index || query.owner.uri !== query.uri) return null;
                words.push(row.n, 5, index, query.field === 'annotation' ? 1 : 0);
                continue;
            }
            if (query.scope.length > 512 || query.path.length > 4096 ||
                (query.group ?? '') !== (row.model.source.group ?? '')) return null;
            words.push(row.n, (query.candidates ? 3 : 0) + (query.role === 'doc' ? 1 : 0), query.scope.length, ...query.scope.map(id),
                query.path.length, ...query.path.map(id));
        }
        if (version >= 2 && keys.size > 65520) return null;
        const result = runAxiom(get(), ['names'], [], words.join(' ') + '\n');
        if (result.status === 1) return null;
        if (result.status !== 0) throw new Error('Axiom name lookup failed');
        const {items, complete} = JSON.parse(decode.decode(result.output));
        if (!complete || items[0] !== version || items.length !== queries.length + 1) return null;
        const spelling = version >= 2 ? [undefined, ...keys.keys()] : [];
        function definition([kind, ...indices], name) {
            if (kind === 0) {
                const found = indices.map(n => declarations[n - 1]);
                return found.some(d => !d) ? null : { declarations: found, draft: false };
            }
            if (kind === 1) return { declarations: [], draft: true };
            const target = rows[indices[0] - 1]?.model;
            if (!target || indices.length !== 1 || kind < 2 || kind > 4) return null;
            if (kind === 4) return { declarations: [], draft: false, target };
            return { declarations: [{ start: 0, end: 0, scope: [], path: [], name,
                kind: kind === 2 ? 'module' : 'document', uri: target.source.uri, group: target.source.group ?? '' }], draft: false };
        }
        const answers = [];
        for (const [i, query] of queries.entries()) {
            const row = items[i + 1];
            if (query.candidates) {
                if (row[0] !== 5) return null;
                const candidates = [];
                for (const [key, found] of row.slice(1)) {
                    const name = spelling[key];
                    const definitions = definition(found, name)?.declarations;
                    if (!name || !definitions?.length) return null;
                    candidates.push({name, definitions});
                }
                answers.push({candidates});
            } else if (query.owner) {
                if (row[0] === 8) answers.push({unsupported:true});
                else if (row[0] === 7) answers.push({values:undefined});
                else if (row[0] === 6) {
                    const values = [];
                    for (const code of row.slice(1)) {
                        if (typeof code === 'string') {
                            if (!/^-?[0-9]+(?:\.[0-9]+)?$/.test(code)) return null;
                            values.push(code);
                            continue;
                        }
                        const token = spelling[Math.floor(code / 3)];
                        if (!token || typeof token !== 'string') return null;
                        values.push(['', '+', '-'][code % 3] + token);
                    }
                    answers.push({values});
                } else return null;
            } else {
                const value = definition(row, query.path?.[0]);
                if (!value) return null;
                answers.push(value);
            }
        }
        return answers;
    }
    return { address, scoped, lookup, fileLinks, addressKey: uri => editorUrl(uri).key };
}

export function createEditor(compile) {
    let module;
    const get = () => module ??= compile();
    const read = createBufferReader(get);
    // Keep only the decision for one immutable settings text. The
    // settings file itself is always read in the default notation.
    let previous, plain = false;
    return Object.freeze({
        ...editorNames(get, input => bufferDocument(read, input)),
        read,
        parseDocument(source, settings, mode) {
            if (settings && settings.uri !== source.uri) {
                if (previous !== settings.text) {
                    const result = read('document', settings.text);
                    plain = result?.draft || result?.plainNotation === true;
                    previous = settings.text;
                }
                if (!plain) return null;
            }
            return bufferDocument(read, source, mode);
        },
        structure(source) {
            const path = source.uri.split(/[?#]/, 1)[0];
            if (/\.(mdx?|jsx)$/i.test(path)) return {sets: [], functions: []};
            const report = read('structure', source.text);
            return report && {sets: report.sets, functions: report.functions};
        },
        builtins() {
            const result = runAxiom(get(), ['builtins'], []);
            if (result.status !== 0) throw new Error('Axiom builtin list unavailable');
            return decode.decode(result.output).trim().split(' ');
        },
        diagnose: (sources, folder, entry, directories) => editorFindings(get(), sources, folder, entry, directories),
    });
}

// The same editor API works in a browser, an extension host or Node.
// Only the supplied compiler module runs. No returned program is started.
export async function createAxiom(binary) {
    const module = binary instanceof WebAssembly.Module ? binary : await WebAssembly.compile(binary);
    function command(args, files, stdin) {
        return runAxiom(module, args, files, stdin);
    }
    function report(args, files, stdin) {
        const { status, output } = command(args, files, stdin);
        const text = decode.decode(output);
        if (![0, 1, 2, 66].includes(status) || !text.startsWith('{')) {
            throw new Error(text || 'Axiom stopped with status ' + status);
        }
        return { status, ...JSON.parse(text) };
    }
    return Object.freeze({
        command,
        ...createEditor(() => module),
        tokens(text) { return report(['tokens'], new Map(), text); },
        check(files, entries) {
            if (!Array.isArray(entries) || !entries.length || !entries.every(relative)) {
                throw new TypeError('Expected one or more relative entry paths');
            }
            return report(['check', '--json', '.', ...entries], files);
        },
        workspace(files, entries, mode = 'json') {
            if (!['json', 'definitions', 'declarations'].includes(mode)) throw new TypeError('Unknown report');
            if (!Array.isArray(entries) || !entries.length || !entries.every(relative)) {
                throw new TypeError('Expected one or more relative entry paths');
            }
            return report(['workspace', '--' + mode, '.', ...entries], files);
        },
        compile(files, entry, target = 'wasm32') {
            if (!relative(entry)) throw new TypeError('Expected a relative entry path');
            const { status, output } = command(['compile', '--target', target, '--project', '.', entry], files);
            if (status !== 0) throw new Error(decode.decode(output) || 'Axiom stopped with status ' + status);
            return output;
        },
    });
}
