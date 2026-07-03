import { ipcMain } from 'electron'
import Store from 'electron-store'

const store = new Store()

export function registerSettingsHandlers(): void {
  ipcMain.handle('settings:get', async (_e, key: string): Promise<unknown> => {
    return store.get(key)
  })

  ipcMain.handle(
    'settings:set',
    async (_e, key: string, value: unknown): Promise<void> => {
      store.set(key, value)
    }
  )
}
