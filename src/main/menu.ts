import { Menu } from 'electron'
import type { BrowserWindow } from 'electron'

export function createMenu(getMainWindow: () => BrowserWindow | null): void {
  const template: Electron.MenuItemConstructorOptions[] = [
    {
      label: 'Textiik',
      submenu: [
        { role: 'about', label: 'About Textiik' },
        { type: 'separator' },
        { role: 'services' },
        { type: 'separator' },
        { role: 'hide', label: 'Hide Textiik' },
        { role: 'hideOthers' },
        { role: 'unhide' },
        { type: 'separator' },
        { role: 'quit', label: 'Quit Textiik' }
      ]
    },
    {
      label: 'File',
      submenu: [
        {
          label: 'Open...',
          accelerator: 'CmdOrCtrl+O',
          click: () => getMainWindow()?.webContents.send('menu:open')
        },
        {
          label: 'Save',
          accelerator: 'CmdOrCtrl+S',
          click: () => getMainWindow()?.webContents.send('menu:save')
        },
        {
          label: 'Save As...',
          accelerator: 'CmdOrCtrl+Shift+S',
          click: () => getMainWindow()?.webContents.send('menu:saveAs')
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
          click: () => getMainWindow()?.webContents.send('menu:toggleView')
        },
        {
          label: 'Toggle Vim Mode',
          accelerator: 'CmdOrCtrl+Shift+V',
          click: () => getMainWindow()?.webContents.send('menu:toggleVim')
        },
        {
          label: 'Toggle Corrections',
          accelerator: 'CmdOrCtrl+Shift+C',
          click: () => getMainWindow()?.webContents.send('menu:toggleCorrections')
        },
        { type: 'separator' },
        { role: 'toggleDevTools' },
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
