import * as path from 'path';
import * as vscode from 'vscode';
import { getConfig }                from './config';
import { Logger }                   from './log';
import { MilkTeaLspClient }         from './lspClient';
import type { LspStatus }           from './lspClient';
import { MilkTeaDebugAdapterFactory, MilkTeaDapSessionTracker } from './dapClient';

// ---------------------------------------------------------------------------
// Output channels (created once, live for the extension lifetime)
// ---------------------------------------------------------------------------

let lspLogger:    Logger | undefined;
let dapLogger:    Logger | undefined;
let traceChannel: vscode.OutputChannel | undefined;
let lastMilkTeaProgramPath: string | undefined;

function milkTeaProgramPathFromEditor(editor: vscode.TextEditor | undefined): string | undefined {
  if (!editor) {
    return undefined;
  }

  const { document } = editor;
  if (document.languageId !== 'milk-tea' || document.uri.scheme !== 'file') {
    return undefined;
  }

  return document.uri.fsPath;
}

function updateLastMilkTeaProgramPath(editor: vscode.TextEditor | undefined): void {
  const programPath = milkTeaProgramPathFromEditor(editor);
  if (programPath) {
    lastMilkTeaProgramPath = programPath;
  }
}

function resolveMilkTeaProgramPath(): string | undefined {
  const activePath = milkTeaProgramPathFromEditor(vscode.window.activeTextEditor);
  if (activePath) {
    lastMilkTeaProgramPath = activePath;
    return activePath;
  }

  for (const editor of vscode.window.visibleTextEditors) {
    const programPath = milkTeaProgramPathFromEditor(editor);
    if (programPath) {
      lastMilkTeaProgramPath = programPath;
      return programPath;
    }
  }

  return lastMilkTeaProgramPath;
}

function resolveMilkTeaWorkingDirectory(
  folder: vscode.WorkspaceFolder | undefined,
  programPath: string | undefined,
): string | undefined {
  if (folder?.uri.scheme === 'file') {
    return folder.uri.fsPath;
  }

  if (programPath) {
    const owningFolder = vscode.workspace.getWorkspaceFolder(vscode.Uri.file(programPath));
    if (owningFolder?.uri.scheme === 'file') {
      return owningFolder.uri.fsPath;
    }

    return path.dirname(programPath);
  }

  return vscode.workspace.workspaceFolders?.find((candidate) => candidate.uri.scheme === 'file')?.uri.fsPath;
}

// ---------------------------------------------------------------------------
// activate
// ---------------------------------------------------------------------------

export async function activate(context: vscode.ExtensionContext): Promise<void> {
  // ── Output channels ────────────────────────────────────────────────────
  const lspChannel = vscode.window.createOutputChannel('Milk Tea LSP',  'milk-tea');
  const dapChannel = vscode.window.createOutputChannel('Milk Tea DAP',  'milk-tea');
  traceChannel     = vscode.window.createOutputChannel('Milk Tea LSP Trace');

  context.subscriptions.push(lspChannel, dapChannel, traceChannel);

  const cfg   = getConfig();
  lspLogger   = new Logger(lspChannel, cfg.lsp.logLevel);
  dapLogger   = new Logger(dapChannel, cfg.dap.logLevel);

  lspLogger.info('Milk Tea extension activating…');
  updateLastMilkTeaProgramPath(vscode.window.activeTextEditor);

  // ── LSP client + status bar ────────────────────────────────────────────
  const lspStatusItem = vscode.window.createStatusBarItem(vscode.StatusBarAlignment.Right, 10000);
  lspStatusItem.command = 'milkTea.viewLspLogs';
  context.subscriptions.push(lspStatusItem);

  const updateLspStatus = (status: LspStatus): void => {
    lspLogger?.info(`LSP status: ${status.state}${status.detail.length > 0 ? ` (${status.detail})` : ''}`);
    switch (status.state) {
      case 'disabled':
        lspStatusItem.text = '$(circle-slash) Milk Tea LSP: Disabled';
        lspStatusItem.tooltip = 'Milk Tea LSP is disabled (milkTea.lsp.enabled = false).';
        break;
      case 'starting':
        lspStatusItem.text = '$(sync~spin) Milk Tea LSP: Starting…';
        lspStatusItem.tooltip = `Milk Tea LSP is starting${status.detail.length > 0 ? ` (${status.detail})` : ''}. Click to view logs.`;
        break;
      case 'retrying':
        lspStatusItem.text = '$(sync~spin) Milk Tea LSP: Retrying…';
        lspStatusItem.tooltip = `Milk Tea LSP startup failed; retrying ${status.detail}. Click to view logs.`;
        break;
      case 'running':
        lspStatusItem.text = '$(check) Milk Tea LSP: Running';
        lspStatusItem.tooltip = 'Milk Tea LSP is running. Click to view logs.';
        break;
      case 'stopping':
        lspStatusItem.text = '$(sync~spin) Milk Tea LSP: Stopping…';
        lspStatusItem.tooltip = 'Milk Tea LSP is stopping.';
        break;
      case 'stopped':
        lspStatusItem.text = '$(circle-slash) Milk Tea LSP: Stopped';
        lspStatusItem.tooltip = 'Milk Tea LSP is stopped. Click to view logs.';
        break;
      case 'failed':
        lspStatusItem.text = '$(error) Milk Tea LSP: Failed';
        lspStatusItem.tooltip = `Milk Tea LSP failed${status.detail.length > 0 ? `: ${status.detail}` : ''}. Click to view logs.`;
        break;
    }
    lspStatusItem.show();
  };

  const lspClient = new MilkTeaLspClient(lspLogger, traceChannel, updateLspStatus);
  context.subscriptions.push({ dispose: () => void lspClient.stop() });

  // ── DAP factory + session tracker ──────────────────────────────────────
  const dapTracker = new MilkTeaDapSessionTracker(dapLogger);
  dapTracker.register(context);

  // ── Commands ───────────────────────────────────────────────────────────
  context.subscriptions.push(
    vscode.commands.registerCommand('milk-tea.showSignature', (signature?: unknown) => {
      const text = typeof signature === 'string' && signature.trim().length > 0
        ? signature
        : 'Function signature';
      void vscode.window.showInformationMessage(text);
    }),

    vscode.commands.registerCommand('milkTea.restartLsp', async () => {
      await lspClient.restart().catch((err: unknown) => {
        void vscode.window.showErrorMessage(`Milk Tea: LSP restart failed — ${err}`);
      });
      void vscode.window.showInformationMessage('Milk Tea: LSP restarted.');
    }),

    vscode.commands.registerCommand('milkTea.viewLspLogs', () => {
      lspLogger?.show(false);
    }),

    vscode.commands.registerCommand('milkTea.viewDapLogs', () => {
      dapLogger?.show(false);
    }),

    vscode.commands.registerCommand('milkTea.restartDap', async () => {
      await dapTracker.stopAll();
      void vscode.window.showInformationMessage(
        'Milk Tea: All active DAP sessions stopped. Start a new debug session to reconnect.',
      );
    }),
  );

  if (cfg.lsp.enabled) {
    void lspClient.startWithRetry({
      onRetrying: (attempt, maxAttempts, delaySeconds, err) => {
        void vscode.window.showWarningMessage(
          `Milk Tea: LSP start failed. Retrying ${attempt}/${maxAttempts} in ${delaySeconds}s...`,
        );
        lspLogger?.warn(
          `LSP startup retry scheduled (${attempt}/${maxAttempts}) in ${delaySeconds}s: ${err}`,
        );
      },
      onExhausted: (maxAttempts, err) => {
        lspLogger?.error(`LSP startup failed after ${maxAttempts} attempts: ${err}`);
      },
    }).catch((err: unknown) => {
      void vscode.window.showErrorMessage(
        `Milk Tea: failed to start LSP server after retries — ${err}. ` +
        `Check milkTea.lsp.serverPath and try "Milk Tea: Restart LSP".`,
      );
    });
  } else {
    updateLspStatus({ state: 'disabled', detail: 'milkTea.lsp.enabled = false' });
  }

  if (cfg.dap.enabled) {
    const dapFactory = new MilkTeaDebugAdapterFactory(dapLogger);
    const defaultLaunchConfiguration = (noDebug = false) => ({
      type: 'milk-tea',
      request: 'launch',
      name: noDebug ? 'Run Milk Tea Program' : 'Debug Milk Tea Program',
      backend: noDebug ? 'process' : 'lldb-dap',
      program: '${file}',
      cwd: '${workspaceFolder}',
      args: [],
      noDebug,
      stopOnEntry: false,
    });

    const dapConfigProvider: vscode.DebugConfigurationProvider = {
      provideDebugConfigurations(_folder) {
        return [
          defaultLaunchConfiguration(false),
          defaultLaunchConfiguration(true),
          {
            type: 'milk-tea',
            request: 'attach',
            name: 'Attach to Process',
            backend: 'lldb-dap',
            pid: 12345,
          },
        ];
      },

      resolveDebugConfiguration(folder, config) {
        let resolvedConfig = config;

        // Allow F5 to work without a launch.json by supplying sane defaults.
        if (!config.type && !config.request && !config.name) {
          resolvedConfig = defaultLaunchConfiguration(config.noDebug === true);
        }

        if (resolvedConfig.type === 'milk-tea' && resolvedConfig.request === 'launch' && resolvedConfig.noDebug === true) {
          resolvedConfig.backend = 'process';
          resolvedConfig.stopOnEntry = false;
        } else if (resolvedConfig.type === 'milk-tea' && !resolvedConfig.backend) {
          resolvedConfig.backend = 'lldb-dap';
        }

        if (resolvedConfig.type === 'milk-tea' && resolvedConfig.request === 'launch') {
          let nextConfig = resolvedConfig;
          let programPath = typeof nextConfig.program === 'string' ? nextConfig.program : undefined;
          const needsDefaultProgram = !programPath || programPath === '${file}';
          if (needsDefaultProgram) {
            programPath = resolveMilkTeaProgramPath();
            if (!programPath) {
              void vscode.window.showErrorMessage(
                'Milk Tea: no active .mt source file is available to launch. Focus a Milk Tea editor and try again.',
              );
              return undefined;
            }

            nextConfig = {
              ...nextConfig,
              program: programPath,
            };
          }

          const needsDefaultCwd = !nextConfig.cwd || nextConfig.cwd === '${workspaceFolder}';
          if (needsDefaultCwd) {
            const cwd = resolveMilkTeaWorkingDirectory(folder, programPath);
            if (cwd) {
              nextConfig = {
                ...nextConfig,
                cwd,
              };
            }
          }

          return nextConfig;
        }

        return resolvedConfig;
      },
    };

    context.subscriptions.push(
      vscode.debug.registerDebugAdapterDescriptorFactory('milk-tea', dapFactory),
      vscode.debug.registerDebugConfigurationProvider('milk-tea', dapConfigProvider),
    );
    dapLogger.info('DAP factory registered for type "milk-tea".');
  } else {
    dapLogger.info('DAP is disabled in settings (milkTea.dap.enabled = false).');
  }

  // ── Watch for config changes ────────────────────────────────────────────
  context.subscriptions.push(
    vscode.window.onDidChangeActiveTextEditor((editor) => {
      updateLastMilkTeaProgramPath(editor);
    }),
    vscode.workspace.onDidChangeConfiguration(async (event) => {
      if (!event.affectsConfiguration('milkTea')) { return; }

      const newCfg = getConfig();

      // Update log level live — no restart needed.
      lspLogger?.setLevel(newCfg.lsp.logLevel);
      dapLogger?.setLevel(newCfg.dap.logLevel);

      // Sync trace level to running client.
      if (lspClient.isRunning) {
        await lspClient.syncTrace();
      }

      // Sync format mode live — no restart needed.
      if (event.affectsConfiguration('milkTea.format.mode') && lspClient.isRunning) {
        await lspClient.syncFormatMode();
      }

      if (event.affectsConfiguration('milkTea.lsp.dependencyResolution') && lspClient.isRunning) {
        await lspClient.syncDependencyResolution();
      }

      if (event.affectsConfiguration('milkTea.lsp.platform') && lspClient.isRunning) {
        await lspClient.syncPlatform();
      }

      // If the server path or enabled flag changed, offer a restart.
      if (
        event.affectsConfiguration('milkTea.lsp.serverPath') ||
        event.affectsConfiguration('milkTea.lsp.enabled')    ||
        event.affectsConfiguration('milkTea.lsp.extraArgs')  ||
        event.affectsConfiguration('milkTea.lsp.retry.enabled') ||
        event.affectsConfiguration('milkTea.lsp.retry.maxAttempts') ||
        event.affectsConfiguration('milkTea.lsp.retry.delaySeconds')
      ) {
        const action = await vscode.window.showInformationMessage(
          'Milk Tea: LSP configuration changed. Restart the language server?',
          'Restart',
          'Later',
        );
        if (action === 'Restart') {
          await lspClient.restart().catch((err: unknown) => {
            void vscode.window.showErrorMessage(`Milk Tea: LSP restart failed — ${err}`);
          });
        }
      }

      if (
        event.affectsConfiguration('milkTea.dap.retry.enabled') ||
        event.affectsConfiguration('milkTea.dap.retry.maxAttempts') ||
        event.affectsConfiguration('milkTea.dap.retry.delaySeconds')
      ) {
        void vscode.window.showInformationMessage(
          'Milk Tea: DAP retry configuration changed. New values apply to future debug sessions.',
        );
      }
    }),
  );

  lspLogger.info('Milk Tea extension activated.');
}

// ---------------------------------------------------------------------------
// deactivate
// ---------------------------------------------------------------------------

export function deactivate(): void {
  // LSP client disposal is handled by the subscription registered in activate().
  // Output channels are also disposed via subscriptions.
}
