const path = require('node:path');
const fs = require('node:fs/promises');
const os = require('node:os');
const { runTests } = require('@vscode/test-electron');

async function main() {
  const workspace = await fs.mkdtemp(path.join(os.tmpdir(), 'axiom-test-'));
  // A person's own notation (src/notation.ts), outside the workspace.
  const config = await fs.mkdtemp(path.join(os.tmpdir(), 'axiom-config-'));
  try {
    const runtime = path.join(workspace, '.runtime');
    await fs.mkdir(runtime, { mode: 0o700 });
    await fs.mkdir(path.join(config, 'axiom'));
    await fs.writeFile(path.join(config, 'axiom', 'axiom.axiom'), 'Axiom {\n    notation = en\n    signs {\n        "|" = "oder"\n    }\n}\n');
    await fs.writeFile(path.join(workspace, 'api.pseudo'), 'project Api {}\n');
    await fs.writeFile(path.join(workspace, 'web.pseudo'), 'project Web { uses Api; doc "$Api und $Missing" }\n');
    await runTests({
      extensionTestsEnv: { XDG_RUNTIME_DIR: runtime, XDG_CONFIG_HOME: config },
      version: process.env.VSCODE_TEST_VERSION || 'stable',
      extensionDevelopmentPath: path.resolve(__dirname, '..'),
      extensionTestsPath: path.resolve(__dirname, '../out/test/integration.js'),
      launchArgs: [workspace, '--user-data-dir=' + path.join(workspace, '.profile'), '--extensions-dir=' + path.join(workspace, '.extensions'), '--disable-extensions', '--skip-welcome', '--skip-release-notes', '--disable-workspace-trust', '--disable-gpu', '--no-sandbox', '--disable-dev-shm-usage', '--password-store=basic']
    });
  } finally {
    await fs.rm(workspace, { recursive: true, force: true });
    await fs.rm(config, { recursive: true, force: true });
  }
}
main().catch(error => { console.error(error); process.exitCode = 1; });
