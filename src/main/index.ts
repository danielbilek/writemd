import { BrowserWindow, app, shell } from 'electron'
import { join, resolve } from 'node:path'
import { readFileSync } from 'node:fs'
import { registerFileHandlers, setRecentFilesCallback, clearRecentFiles, getRecentFiles } from './ipc/file'
import {
  applyStoredSettingsMutation,
  getStoredBackdropMode,
  getStoredSettings,
  registerSettingsHandlers
} from './ipc/settings'
import { registerCorrectionHandlers } from './ipc/corrections'
import { registerBackgroundMediaHandlers, registerBackgroundMediaScheme } from './media'
import { createMenu } from './menu'
import type { BrowserWindow as BW } from 'electron'

/** File paths waiting for a renderer window that can load them. */
let pendingFiles: string[] = []
let appIsReady = false

// Custom schemes must be privileged before Electron becomes ready.
registerBackgroundMediaScheme()

/** Resolve a file path to absolute, returning null if it can't be read. */
function resolveFilePath(p: string): string | null {
  try {
    const abs = resolve(p)
    readFileSync(abs)
    return abs
  } catch {
    return null
  }
}

function getTargetWindow(): BW | null {
  return BrowserWindow.getFocusedWindow() ?? BrowserWindow.getAllWindows().find((win) => !win.isDestroyed()) ?? null
}

function openExternalUrl(url: string): void {
  try {
    const protocol = new URL(url).protocol
    if (protocol === 'http:' || protocol === 'https:' || protocol === 'mailto:') {
      void shell.openExternal(url)
    }
  } catch {
    // Ignore malformed or unsupported external URLs.
  }
}

/** Send a file path to a window's renderer for loading. */
function openPathInWindow(win: BW, filePath: string): void {
  win.webContents.send('menu:openByPath', filePath)
}

function openPathWhenWindowReady(win: BW, filePath: string): void {
  const open = (): void => {
    if (win.isDestroyed()) return
    if (!win.isVisible()) win.show()
    win.focus()
    openPathInWindow(win, filePath)
  }

  if (win.webContents.isLoading()) {
    win.webContents.once('did-finish-load', open)
  } else {
    open()
  }
}

function flushPendingFiles(win = getTargetWindow()): void {
  if (!win || pendingFiles.length === 0) return

  const files = pendingFiles
  pendingFiles = []
  for (const file of files) {
    openPathWhenWindowReady(win, file)
  }
}

function getOrCreateWindow(): BW {
  const win = getTargetWindow()
  return win ?? createWindow()
}

function queueFileOpen(filePath: string): void {
  pendingFiles.push(filePath)
  if (!appIsReady) return

  const win = getOrCreateWindow()
  flushPendingFiles(win)
}

/**
 * open-file must be registered before app.whenReady().
 * On macOS, the event can fire before the app is ready, or while the app is
 * running with no windows. Queue the path and make sure a window exists when
 * the app is ready.
 */
app.on('open-file', (e, filePath) => {
  e.preventDefault()
  queueFileOpen(filePath)
})

/** Create a new editor window. */
function createWindow(): BW {
  const backdropMode = getStoredBackdropMode()
  const win = new BrowserWindow({
    width: 900,
    height: 700,
    minWidth: 500,
    minHeight: 400,
    titleBarStyle: 'hiddenInset',
    transparent: true,
    hasShadow: false,
    ...(backdropMode === 'glass'
      ? { vibrancy: 'under-window' as const, visualEffectState: 'active' as const }
      : {}),
    backgroundColor: '#00000000',
    show: false,
    webPreferences: {
      preload: join(__dirname, '../preload/index.cjs'),
      sandbox: true,
      contextIsolation: true,
      nodeIntegration: false,
      spellcheck: false
    }
  })
  win.setHasShadow(false)

  win.on('ready-to-show', () => {
    win.show()
  })

  win.webContents.setWindowOpenHandler(({ url }) => {
    openExternalUrl(url)
    return { action: 'deny' }
  })

  win.webContents.on('will-navigate', (event, url) => {
    event.preventDefault()
    openExternalUrl(url)
  })

  if (process.env['ELECTRON_RENDERER_URL']) {
    win.loadURL(process.env['ELECTRON_RENDERER_URL'])
  } else {
    win.loadFile(join(__dirname, '../renderer/index.html'))
  }

  return win
}

/** Rebuild the menu with updated recent files list. */
function rebuildMenu(): void {
  createMenu({
    getFocusedWindow: () => BrowserWindow.getFocusedWindow(),
    createWindow: () => createWindow(),
    openFile: (win, filePath) => {
      openPathWhenWindowReady(win, filePath)
    },
    clearRecentFiles: () => {
      clearRecentFiles()
      rebuildMenu()
    },
    getRecentFiles: () => getRecentFiles(),
    getAppearanceProfiles: () => getStoredSettings().appearanceProfiles,
    getActiveAppearanceProfileId: () => getStoredSettings().activeAppearanceProfileId,
    switchAppearanceProfile: (profileId) => {
      void applyStoredSettingsMutation({ type: 'switchProfile', profileId })
    }
  })
}

app.whenReady().then(() => {
  appIsReady = true

  registerFileHandlers()
  registerSettingsHandlers({ onSettingsChanged: () => rebuildMenu() })
  registerCorrectionHandlers()
  registerBackgroundMediaHandlers()

  // Rebuild menu whenever recent files change
  setRecentFilesCallback(() => rebuildMenu())

  // Initial menu build
  rebuildMenu()

  // Create first window
  const firstWin = createWindow()

  // Check for file passed via CLI argv: textik file.md
  if (pendingFiles.length === 0) {
    for (const arg of process.argv.slice(1)) {
      if (arg.startsWith('-')) continue
      const filePath = resolveFilePath(arg)
      if (filePath) {
        pendingFiles.push(filePath)
        break
      }
    }
  }

  flushPendingFiles(firstWin)

  app.on('activate', () => {
    const win = getOrCreateWindow()
    flushPendingFiles(win)
  })
})

app.on('window-all-closed', () => {
  if (process.platform !== 'darwin') {
    app.quit()
  }
})
