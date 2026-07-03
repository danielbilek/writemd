import { ipcMain, dialog } from 'electron'
import fs from 'node:fs'
import path from 'node:path'
import type { FileData } from '../../shared/types'

export function registerFileHandlers(): void {
  ipcMain.handle('file:open', async (): Promise<FileData | null> => {
    const result = await dialog.showOpenDialog({
      properties: ['openFile'],
      filters: [{ name: 'Markdown', extensions: ['md', 'markdown', 'txt', 'mdx'] }]
    })
    if (result.canceled || result.filePaths.length === 0) return null

    const filePath = result.filePaths[0]
    const content = fs.readFileSync(filePath, 'utf-8')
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
      return { path: result.filePath, content, name: path.basename(result.filePath) }
    }
  )
}
