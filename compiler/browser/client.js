(() => {
    'use strict';
    const get = id => document.getElementById(id);
    const { binary, worker, examples, units } = JSON.parse(get('data').textContent);
    get('data').remove();
    const host = URL.createObjectURL(new Blob([worker], { type: 'text/javascript' }));
    const seed = Uint8Array.from(atob(binary), c => c.charCodeAt(0));
    const compiler = WebAssembly.compile(seed);
    const input = get('input'), paint = get('paint'), lines = get('lines');
    const target = get('target'), example = get('example'), output = get('output');
    const save = get('save'), copy = get('copy'), reset = get('reset'), run = get('run');
    const terminal = get('console'), exit = get('exit'), state = get('state');
    const idle = terminal.textContent;
    const runLabel = run.querySelector('span');
    const runText = runLabel.textContent, runTitle = run.title, resetTitle = reset.title;
    const drafts = new Map(Object.entries(examples));
    const project = new Map(Object.entries(units));
    const unit = get('unit'), surface = get('surface');
    const singleSurface = surface.textContent;
    const entry = example.querySelector('[data-entry]').dataset;
    for (const name of [...project.keys()].sort()) unit.add(new Option(name, name));
    unit.value = entry.initial;
    const decode = new TextDecoder();
    let selfBuild, file, product, timer, revision = 0, build, execution;
    const original = () => selfBuild ? units[file] : examples[file];
    const command = () => selfBuild ? 'axiomc ' + entry.argument : 'WebAssembly · main(0)';
    function snapshot() {
        return selfBuild ? { project, entry: entry.entry, argument: entry.argument } : { source: input.value };
    }

    // Only fixed token classes enter the DOM. Insert every source byte as text.
    function highlight(element, text) {
        const chunks = document.createDocumentFragment();
        const pattern = /(\/\/[^\n]*|# [^\n]*)|("(?:[^"\\\n]|\\.)*")|(?<![\p{L}\p{N}_])(?:(?:(let|var|in|return|while|if|else|import|from|namespace|struct|public|static|const|auto|inline|fn|pub|func|export|function|true|false|include|mov|movq|movl|ret|call|callq|bl|ldr|str|jmp|addq|subq)|(Integer|Number|Text|Bool|Terminal|Int64|int64_t|i64|double|bool|int|number|void|std|Swift)|(\d+(?:\.\d+)?))(?![\p{L}\p{N}_])|([\p{L}_][\p{L}\p{N}_]*)(?=\s*[:(]))/gu;
        const classes = ['comment', 'literal', 'keyword', 'type', 'number', 'function'];
        let start = 0;
        for (const match of text.matchAll(pattern)) {
            chunks.append(text.slice(start, match.index));
            const node = document.createElement('span');
            node.className = classes[match.slice(1).findIndex(s => s !== undefined)];
            node.textContent = match[0];
            chunks.append(node);
            start = match.index + match[0].length;
        }
        chunks.append(text.slice(start));
        element.replaceChildren(chunks);
    }

    function cursor() {
        const prefix = input.value.slice(0, input.selectionStart).split('\n');
        get('position').textContent = 'Line ' + prefix.length + ' · Column ' + (Array.from(prefix.at(-1)).length + 1);
    }
    function scroll() {
        lines.scrollTop = paint.scrollTop = input.scrollTop;
        paint.scrollLeft = input.scrollLeft;
    }
    function paintSource() {
        const text = input.value;
        if (text.length <= 65536) highlight(paint, text + '\n');
        else paint.textContent = text + '\n';
        lines.textContent = text.split('\n').map((_, i) => i + 1).join('\n') + '\n\n';
        reset.disabled = original() === text;
        cursor();
        scroll();
    }
    function hex(bytes) {
        const rows = [];
        for (let i = 0; i < bytes.length; i += 16) {
            const line = [...bytes.subarray(i, i + 16)].map(n => n.toString(16).padStart(2, '0'));
            rows.push(i.toString(16).padStart(8, '0') + '   ' + line.join(' '));
        }
        return rows.join('\n');
    }
    function setStatus(text, css = '') {
        state.className = css;
        state.textContent = text;
    }

    // Each request has a private instance and a hard deadline. A replaced
    // request cannot publish a late result, even while the module loads.
    function start(request, deliver) {
        const job = { cancel() { job.closed = true; clearTimeout(deadline); job.thread?.terminate(); } };
        function finish(result) {
            if (job.closed) return;
            job.cancel();
            deliver(result);
        }
        const deadline = setTimeout(() => finish({ error: 'Time limit exceeded.' }), request.project ? 30000 : request.execute ? 3500 : 12000);
        compiler.then(module => {
            if (job.closed) return;
            const thread = job.thread = new Worker(host);
            thread.onmessage = e => finish(e.data);
            thread.onerror = e => finish({ error: e.message || 'Could not start the worker.' });
            thread.postMessage({ ...request, compiler: module });
        }).catch(error => finish({ error: error.message }));
        return job;
    }
    function translate(delay = 0) {
        clearTimeout(timer);
        build?.cancel();
        const id = ++revision;
        const option = target.selectedOptions[0], family = option.parentElement;
        const binary = family.dataset.format === 'bytes';
        const request = { ...snapshot(), op: family.dataset.op, target: option.value };
        product = null;
        copy.disabled = save.disabled = true;
        get('size').textContent = output.textContent = '';
        output.className = '';
        output.scrollTop = output.scrollLeft = 0;
        const filename = option.dataset.file;
        const name = selfBuild ? 'axiomc' + (binary ? filename.slice(4) : '-' + filename) : filename;
        get('file').textContent = name;
        if (!selfBuild && !request.source.trim()) { setStatus('Enter Axiom code'); return; }
        setStatus('Compiling…');
        timer = setTimeout(() => {
            build = start(request, ({ output: bytes, error }) => {
                if (id !== revision) return;
                if (error) {
                    const hint = selfBuild ? '' : request.op === 'gen'
                        ? '\n\nFor programs that use I/O, choose assembly, ELF or WebAssembly.'
                        : '\n\nCheck the main function and its signature.';
                    output.textContent = error + ((request.op === 'gen' && /scalar function|Unsupported/.test(error)) || error.includes('main') ? hint : '');
                    output.className = 'error';
                    setStatus('Error', 'error');
                    return;
                }
                const preview = bytes.subarray(0, binary ? 4096 : 65536);
                const text = binary ? hex(preview) : decode.decode(preview);
                if (binary) output.textContent = text;
                else highlight(output, text);
                product = { bytes, name, binary, target: request.target };
                save.disabled = false;
                copy.disabled = binary;
                if (selfBuild && request.target === 'wasm32') {
                    const same = bytes.length === seed.length && seed.every((b, i) => b === bytes[i]);
                    setStatus(same ? 'Matches the original byte for byte' : 'Compiler changed', 'good');
                } else {
                    setStatus(preview.length < bytes.length ? 'Partial preview' : binary ? 'Hex view' : 'Compiled', 'good');
                }
                get('size').textContent = bytes.length.toLocaleString('en-US') + (bytes.length === 1 ? ' byte' : ' bytes');
            });
        }, delay);
    }

    function stopped() {
        execution?.cancel();
        execution = null;
        run.classList.remove('active');
        runLabel.textContent = runText;
        run.title = runTitle;
    }
    function execute() {
        const cancel = !!execution;
        stopped();
        terminal.textContent = '';
        terminal.className = '';
        if (cancel) { exit.textContent = 'Stopped'; return; }
        run.classList.add('active');
        run.title = runLabel.textContent = run.dataset.stop;
        exit.textContent = 'Running WebAssembly…';
        const request = { ...snapshot(), execute: true, op: 'compile', target: 'wasm32' };
        if (product?.target === 'wasm32') request.moduleBytes = product.bytes;
        execution = start(request, result => {
            stopped();
            exit.textContent = result.error ? 'Run failed' : (selfBuild ? command() : 'WebAssembly') + ' · Exit code ' + result.status;
            terminal.className = result.error ? 'error' : 'result';
            terminal.textContent = result.error || decode.decode(result.output) || ('Exit code ' + result.status);
            if (!result.error && !result.output.length) exit.textContent = command();
        });
    }
    function changed(delay) {
        (selfBuild ? project : drafts).set(file, input.value);
        stopped();
        exit.textContent = command();
        terminal.className = '';
        terminal.textContent = selfBuild ? 'Edit the help text in command.ax, then select Run.' : idle;
        paintSource();
        translate(delay);
    }
    function showFile() {
        file = selfBuild ? unit.value : example.value;
        input.value = (selfBuild ? project : drafts).get(file);
        const help = selfBuild && file === entry.initial ? input.value.indexOf('helpText:') : -1;
        const pos = Math.max(0, help);
        input.setSelectionRange(pos, pos);
        const row = input.value.slice(0, pos).split('\n').length;
        input.scrollTop = Math.max(0, row - 2) * parseFloat(getComputedStyle(input).lineHeight);
        input.scrollLeft = 0;
        paintSource();
    }
    function choose() {
        const option = example.selectedOptions[0];
        selfBuild = !!option.dataset.entry;
        get('single').hidden = selfBuild;
        get('files').hidden = !selfBuild;
        target.querySelector('[data-op="gen"]').disabled = selfBuild;
        surface.textContent = selfBuild ? 'Axiom · ' + project.size + ' files' : singleSurface;
        reset.title = selfBuild ? reset.dataset.file : resetTitle;
        reset.setAttribute('aria-label', reset.title);
        target.value = option.dataset.target;
        showFile();
        changed(0);
    }
    run.onclick = execute;
    example.onchange = choose;
    unit.onchange = showFile;
    target.onchange = () => translate();
    reset.onclick = () => {
        (selfBuild ? project : drafts).set(file, original());
        showFile();
        changed(0);
    };
    input.oninput = () => changed(180);
    input.onscroll = scroll;
    input.onselectionchange = cursor;
    window.onkeydown = e => {
        if (e.key === 'Enter' && (e.ctrlKey || e.metaKey) && !e.repeat) {
            e.preventDefault();
            execute();
        }
    };
    save.onclick = () => {
        if (!product) return;
        const a = document.createElement('a');
        a.href = URL.createObjectURL(new Blob([product.bytes], { type: 'application/octet-stream' }));
        a.download = product.name;
        a.click();
        setTimeout(() => URL.revokeObjectURL(a.href), 30000);
    };
    copy.onclick = async () => {
        const held = product;
        if (!held || held.binary) return;
        try {
            await navigator.clipboard.writeText(decode.decode(held.bytes));
            if (held === product) setStatus('Copied', 'good');
        } catch {
            if (held !== product) return;
            const partial = held.bytes.length > 65536;
            setStatus(partial ? 'Download the full file' : 'Copy the selected code');
            if (!partial) window.getSelection().selectAllChildren(output);
        }
    };
    choose();
})();
