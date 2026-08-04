import { ipcMain, dialog } from 'electron'
import fs from 'node:fs'
import path from 'node:path'
import Store from 'electron-store'
import type { FileData, RecentFile } from '../../shared/types'

const store = new Store()

/** Read recent files from electron-store (max 10). */
export function getRecentFiles(): RecentFile[] {
  return (store.get('recentFiles') as RecentFile[] | undefined) ?? []
}

/** Add a file to the recent list (dedup by path, most recent first, max 10). */
export function addRecentFile(filePath: string, name: string): RecentFile[] {
  const recent = getRecentFiles().filter((f) => f.path !== filePath)
  recent.unshift({ path: filePath, name })
  const trimmed = recent.slice(0, 10)
  store.set('recentFiles', trimmed)
  return trimmed
}

/** Callback that fires whenever the recent files list changes. */
let onRecentFilesChanged: ((recent: RecentFile[]) => void) | null = null

export function setRecentFilesCallback(cb: (recent: RecentFile[]) => void): void {
  onRecentFilesChanged = cb
}

/** Clear the recent files list. */
export function clearRecentFiles(): void {
  store.set('recentFiles', [])
  onRecentFilesChanged?.([])
}

export function registerFileHandlers(): void {
  ipcMain.handle('file:open', async (): Promise<FileData | null> => {
    const result = await dialog.showOpenDialog({
      properties: ['openFile'],
      filters: [{ name: 'Markdown', extensions: ['md', 'markdown', 'txt', 'mdx'] }]
    })
    if (result.canceled || result.filePaths.length === 0) return null

    const filePath = result.filePaths[0]
    const content = fs.readFileSync(filePath, 'utf-8')

    // Track in recent files
    const recent = addRecentFile(filePath, path.basename(filePath))
    onRecentFilesChanged?.(recent)

    return { path: filePath, content, name: path.basename(filePath) }
  })

  ipcMain.handle('file:save', async (_e, filePath: string, content: string): Promise<void> => {
    fs.writeFileSync(filePath, content, 'utf-8')
  })

  ipcMain.handle(
    'file:saveAs',
    async (_e, content: string): Promise<FileData | null> => {
      const result = await dialog.showSaveDialog({
        defaultPath: 'untitled.md',
        filters: [{ name: 'Markdown', extensions: ['md'] }]
      })
      if (result.canceled || !result.filePath) return null

      fs.writeFileSync(result.filePath, content, 'utf-8')

      // Track in recent files
      const recent = addRecentFile(result.filePath, path.basename(result.filePath))
      onRecentFilesChanged?.(recent)

      return { path: result.filePath, content, name: path.basename(result.filePath) }
    }
  )

  ipcMain.handle('file:openByPath', async (_e, filePath: string): Promise<FileData | null> => {
    try {
      const content = fs.readFileSync(filePath, 'utf-8')
      const recent = addRecentFile(filePath, path.basename(filePath))
      onRecentFilesChanged?.(recent)
      return { path: filePath, content, name: path.basename(filePath) }
    } catch {
      return null
    }
  })

  ipcMain.handle('file:getRecent', async (): Promise<RecentFile[]> => {
    return getRecentFiles()
  })

  ipcMain.handle('file:clearRecent', async (): Promise<void> => {
    store.set('recentFiles', [])
    onRecentFilesChanged?.([])
  })
}
