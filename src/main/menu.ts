import { Menu, type BrowserWindow, type MenuItemConstructorOptions } from 'electron'
import type { AppearanceProfile, RecentFile } from '../shared/types'

type MenuAction = 'open' | 'save' | 'saveAs' | 'toggleView' | 'togglePreview' | 'toggleVim' | 'toggleCorrections' | 'appearance'

interface CreateMenuOptions {
  getFocusedWindow: () => BrowserWindow | null
  createWindow: () => void
  openFile: (win: BrowserWindow, filePath: string) => void
  getRecentFiles: () => RecentFile[]
  clearRecentFiles: () => void
  getAppearanceProfiles: () => AppearanceProfile[]
  getActiveAppearanceProfileId: () => string
  switchAppearanceProfile: (profileId: string) => void
  checkForUpdates: () => void
  showDeveloperTools: boolean
}

/** Build and set the application menu. Call again whenever recent files change. */
export function createMenu(opts: CreateMenuOptions): void {
  const {
    getFocusedWindow,
    createWindow,
    openFile,
    getRecentFiles,
    clearRecentFiles,
    getAppearanceProfiles,
    getActiveAppearanceProfileId,
    switchAppearanceProfile,
    checkForUpdates,
    showDeveloperTools
  } = opts

  const send = (action: MenuAction, data?: string): void => {
    const win = getFocusedWindow()
    if (win && !win.isDestroyed()) {
      win.webContents.send(`menu:${action}`, data)
    }
  }

  const developerToolsItems: MenuItemConstructorOptions[] = showDeveloperTools
    ? [{ type: 'separator' }, { role: 'toggleDevTools' }]
    : []
  const recent = getRecentFiles()
  const activeAppearanceProfileId = getActiveAppearanceProfileId()
  const profileSubmenu: MenuItemConstructorOptions[] = getAppearanceProfiles().map((profile) => ({
    label: profile.name,
    type: 'radio' as const,
    checked: profile.id === activeAppearanceProfileId,
    click: () => switchAppearanceProfile(profile.id)
  }))

  const recentSubmenu: MenuItemConstructorOptions[] = recent.length > 0
    ? [
        ...recent.map((f, i) => ({
          label: `${i < 9 ? `${i + 1}  ` : ''}${f.name}`,
          click: () => {
            const win = getFocusedWindow()
            if (win) openFile(win, f.path)
          }
        })),
        { type: 'separator' as const },
        {
          label: 'Clear Recent Files',
          click: () => clearRecentFiles()
        }
      ]
    : [
        { label: 'No Recent Files', enabled: false }
      ]

  const template: MenuItemConstructorOptions[] = [
    {
      label: 'Write.md',
      submenu: [
        { role: 'about', label: 'About Write.md' },
        {
          label: 'Check for Updates...',
          click: () => checkForUpdates()
        },
        { type: 'separator' },
        {
          label: 'Appearance...',
          accelerator: 'CmdOrCtrl+,',
          click: () => send('appearance')
        },
        {
          label: 'Profiles',
          submenu: profileSubmenu.length > 0
            ? profileSubmenu
            : [{ label: 'No Profiles', enabled: false }]
        },
        { type: 'separator' },
        { role: 'services' },
        { type: 'separator' },
        { role: 'hide', label: 'Hide Write.md' },
        { role: 'hideOthers' },
        { role: 'unhide' },
        { type: 'separator' },
        { role: 'quit', label: 'Quit Write.md' }
      ]
    },
    {
      label: 'File',
      submenu: [
        {
          label: 'New Window',
          accelerator: 'CmdOrCtrl+N',
          click: () => createWindow()
        },
        { type: 'separator' },
        {
          label: 'Open...',
          accelerator: 'CmdOrCtrl+O',
          click: () => send('open')
        },
        {
          label: 'Open Recent',
          submenu: recentSubmenu
        },
        { type: 'separator' },
        {
          label: 'Save',
          accelerator: 'CmdOrCtrl+S',
          click: () => send('save')
        },
        {
          label: 'Save As...',
          accelerator: 'CmdOrCtrl+Shift+S',
          click: () => send('saveAs')
        }
      ]
    },
    {
      label: 'Edit',
      submenu: [
        { role: 'undo' },
        { role: 'redo' },
        { type: 'separator' },
        { role: 'cut' },
        { role: 'copy' },
        { role: 'paste' },
        { role: 'selectAll' }
      ]
    },
    {
      label: 'View',
      submenu: [
        {
          label: 'Toggle Split View',
          accelerator: 'CmdOrCtrl+/',
          click: () => send('toggleView')
        },
        {
          label: 'Toggle Preview',
          accelerator: 'CmdOrCtrl+P',
          click: () => send('togglePreview')
        },
        {
          label: 'Toggle Vim Mode',
          accelerator: 'CmdOrCtrl+Shift+V',
          click: () => send('toggleVim')
        },
        {
          label: 'Toggle Corrections',
          accelerator: 'CmdOrCtrl+Shift+C',
          click: () => send('toggleCorrections')
        },
        ...developerToolsItems,
        { type: 'separator' },
        { role: 'togglefullscreen' }
      ]
    },
    {
      label: 'Window',
      submenu: [
        { role: 'minimize' },
        { role: 'zoom' },
        { type: 'separator' },
        { role: 'front' }
      ]
    }
  ]

  const menu = Menu.buildFromTemplate(template)
  Menu.setApplicationMenu(menu)
}
