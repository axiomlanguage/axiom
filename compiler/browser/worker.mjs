// Appended to wasm-host.mjs as a dedicated worker. No user text becomes JS.
self.onmessage = ({ data: { compiler, source, op, target, execute, project, entry, argument, moduleBytes } }) => {
    try {
        const name = 'main.ax';
        const args = project ? ['compile', '--target', target, '--project', '.', entry]
            : op === 'gen' ? ['gen', name, '--to', target, '--from', 'compact']
            : ['compile', '--target', target, name, '--from', 'compact'];
        const built = moduleBytes ? { status: 0, output: moduleBytes }
            : runAxiom(compiler, args, project ?? new Map([[name, source]]), '', { limit: (project ? 32 : 8) << 20 });
        if (built.status !== 0) {
            const error = new TextDecoder().decode(built.output).trim();
            throw new Error(error || 'Compiler exited with status ' + built.status);
        }
        if (!execute) {
            self.postMessage(built, [built.output.buffer]);
            return;
        }
        if (target !== 'wasm32' || op !== 'compile') throw new Error('Expected a WebAssembly module.');
        const program = new WebAssembly.Module(built.output);
        const result = runAxiom(program, argument ? [argument] : [], new Map(), '', { limit: 65536, throwTraps: true });
        self.postMessage(result, [result.output.buffer]);
    } catch (error) {
        self.postMessage({ error: error.message || String(error) });
    }
};
