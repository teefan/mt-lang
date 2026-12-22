import * as vscode from 'vscode';

export type LogLevel = 'off' | 'error' | 'warn' | 'info' | 'debug' | 'trace';
export type FormatterMode = 'tidy' | 'preserve' | 'safe' | 'canonical';
export type DependencyResolutionMode = 'auto' | 'live' | 'locked' | 'frozen';
export type PlatformOverride = 'auto' | 'linux' | 'windows' | 'wasm' | 'android';

export interface RetryConfig {
  enabled: boolean;
  maxAttempts: number;
  delaySeconds: number;
}

export interface MilkTeaConfig {
  lsp: {
    enabled: boolean;
    serverPath: string;
    extraArgs: string[];
    logLevel: LogLevel;
    traceServer: 'off' | 'messages' | 'verbose';
    dependencyResolution: DependencyResolutionMode;
    platform: PlatformOverride;
    retry: RetryConfig;
  };
  dap: {
    enabled: boolean;
    serverPath: string;
    extraArgs: string[];
    logLevel: LogLevel;
    retry: RetryConfig;
  };
  format: {
    mode: FormatterMode;
  };
}

export function getConfig(): MilkTeaConfig {
  const cfg = vscode.workspace.getConfiguration('milkTea');
  return {
    lsp: {
      enabled:     cfg.get<boolean>('lsp.enabled', true),
      serverPath:  cfg.get<string>('lsp.serverPath', 'mtc'),
      extraArgs:   cfg.get<string[]>('lsp.extraArgs', []),
      logLevel:    cfg.get<LogLevel>('lsp.logLevel', 'info'),
      traceServer: cfg.get<'off' | 'messages' | 'verbose'>('lsp.traceServer', 'off'),
      dependencyResolution: cfg.get<DependencyResolutionMode>('lsp.dependencyResolution', 'auto'),
      platform: cfg.get<PlatformOverride>('lsp.platform', 'auto'),
      retry: {
        enabled:     cfg.get<boolean>('lsp.retry.enabled', true),
        maxAttempts: cfg.get<number>('lsp.retry.maxAttempts', 3),
        delaySeconds: cfg.get<number>('lsp.retry.delaySeconds', 10),
      },
    },
    dap: {
      enabled:    cfg.get<boolean>('dap.enabled', true),
      serverPath: cfg.get<string>('dap.serverPath', 'mtc'),
      extraArgs:  cfg.get<string[]>('dap.extraArgs', []),
      logLevel:   cfg.get<LogLevel>('dap.logLevel', 'info'),
      retry: {
        enabled:      cfg.get<boolean>('dap.retry.enabled', true),
        maxAttempts:  cfg.get<number>('dap.retry.maxAttempts', 3),
        delaySeconds: cfg.get<number>('dap.retry.delaySeconds', 10),
      },
    },
    format: {
      mode: cfg.get<FormatterMode>('format.mode', 'tidy'),
    },
  };
}
