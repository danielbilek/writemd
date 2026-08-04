import { useState, useRef, useCallback } from 'react'

export interface UseFileReturn {
  filePath: string | null
  fileName: string
  content: string
  dirty: boolean
  setContent: (value: string) => void
  openFile: () => Promise<void>
  openFileByPath: (path: string) => Promise<void>
  saveFile: () => Promise<void>
  saveFileAs: () => Promise<void>
}

const UNTITLED = 'Untitled.md'

export function useFile(): UseFileReturn {
  const [filePath, setFilePath] = useState<string | null>(null)
  const [fileName, setFileName] = useState<string>(UNTITLED)
  const [content, setContent] = useState<string>('')
  const [savedContent, setSavedContent] = useState<string>('')
  const dirty = content !== savedContent

  const saveTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null)

  const openFile = useCallback(async (): Promise<void> => {
    const data = await window.textik.openFile()
    if (!data) return
    setFilePath(data.path)
    setFileName(data.name)
    setContent(data.content)
    setSavedContent(data.content)
  }, [])

  const openFileByPath = useCallback(async (path: string): Promise<void> => {
    const data = await window.textik.openFileByPath(path)
    if (!data) return
    setFilePath(data.path)
    setFileName(data.name)
    setContent(data.content)
    setSavedContent(data.content)
  }, [])

  const saveFile = useCallback(async (): Promise<void> => {
    if (!filePath) {
      return saveFileAs()
    }
    await window.textik.saveFile(filePath, content)
    setSavedContent(content)
  }, [filePath, content])

  const saveFileAs = useCallback(async (): Promise<void> => {
    const data = await window.textik.saveFileAs(content)
    if (!data) return
    setFilePath(data.path)
    setFileName(data.name)
    setSavedContent(content)
  }, [content])

  // Auto-save: debounced 1s after typing stops (only when file has a path)
  const debouncedSave = useCallback(
    (next: string) => {
      if (!filePath) return
      if (saveTimerRef.current) clearTimeout(saveTimerRef.current)
      saveTimerRef.current = setTimeout(async () => {
        await window.textik.saveFile(filePath, next)
        setSavedContent(next)
      }, 1000)
    },
    [filePath]
  )

  const handleSetContent = useCallback(
    (value: string) => {
      setContent(value)
      debouncedSave(value)
    },
    [debouncedSave]
  )

  return {
    filePath,
    fileName,
    content,
    dirty,
    setContent: handleSetContent,
    openFile,
    openFileByPath,
    saveFile,
    saveFileAs
  }
}
