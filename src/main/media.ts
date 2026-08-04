import { BrowserWindow, dialog, ipcMain, net, protocol, type OpenDialogOptions } from 'electron'
import fs from 'node:fs'
import path from 'node:path'
import { pathToFileURL } from 'node:url'
import { randomUUID } from 'node:crypto'
import Store from 'electron-store'
import { normalizeCustomTheme, type BackgroundMedia, type BackgroundMediaKind } from '../shared/types'

const MEDIA_SCHEME = 'textik-media'
const MEDIA_AUTHORIZATION_KEY = 'backgroundMediaAuthorization'
const MEDIA_ID = /^[a-z0-9_-]{1,128}$/
const MEDIA_EXTENSIONS = new Set(['.jpg', '.jpeg', '.png', '.gif', '.mp4'])
const store = new Store()
const ephemeralMedia = new Map<string, BackgroundMedia>()
let protocolRegistered = false

type MediaAuthorizationMap = Record<string, BackgroundMedia>

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null
}

export function registerBackgroundMediaScheme(): void {
  if (protocolRegistered) return

  protocol.registerSchemesAsPrivileged([{
    scheme: MEDIA_SCHEME,
    privileges: {
      standard: true,
      secure: true,
      supportFetchAPI: true,
      stream: true
    }
  }])
  protocolRegistered = true
}

function mediaKindForPath(filePath: string): BackgroundMediaKind | null {
  const extension = path.extname(filePath).toLowerCase()
  if (extension === '.mp4') return 'video'
  return MEDIA_EXTENSIONS.has(extension) ? 'image' : null
}

function validateSelectedPath(filePath: string): string {
  const absolutePath = path.resolve(filePath)
  const kind = mediaKindForPath(absolutePath)
  if (!kind) throw new Error('Unsupported background media type')

  const stat = fs.statSync(absolutePath)
  if (!stat.isFile()) throw new Error('Background media is not a file')
  return absolutePath
}

function normalizeStoredMedia(value: unknown): BackgroundMedia | null {
  return normalizeCustomTheme({ backgroundMedia: value }).backgroundMedia
}

function readPersistedMedia(): MediaAuthorizationMap {
  const stored = store.get(MEDIA_AUTHORIZATION_KEY) as unknown
  const legacyMedia = normalizeStoredMedia(stored)
  if (legacyMedia) {
    const migrated = { [legacyMedia.id]: legacyMedia }
    store.set(MEDIA_AUTHORIZATION_KEY, migrated)
    return migrated
  }

  if (!isRecord(stored)) return {}
  const media: MediaAuthorizationMap = {}
  for (const [id, value] of Object.entries(stored)) {
    if (!MEDIA_ID.test(id)) continue
    const normalized = normalizeStoredMedia(value)
    if (normalized?.id === id) media[id] = normalized
  }
  return media
}

function getAuthorizedMedia(id: string): BackgroundMedia | null {
  const persisted = readPersistedMedia()[id]
  return persisted ?? ephemeralMedia.get(id) ?? null
}

function getMediaId(requestUrl: string): string | null {
  try {
    const url = new URL(requestUrl)
    if (
      url.protocol !== `${MEDIA_SCHEME}:` ||
      !MEDIA_ID.test(url.hostname) ||
      url.port ||
      url.username ||
      url.password ||
      url.search ||
      url.hash ||
      (url.pathname !== '' && url.pathname !== '/')
    ) {
      return null
    }
    return url.hostname
  } catch {
    return null
  }
}

function isReadableMedia(media: BackgroundMedia): boolean {
  try {
    validateSelectedPath(media.path)
    return true
  } catch {
    return false
  }
}

/** Remove only authorizations whose opaque IDs are not retained by any profile. */
export function syncBackgroundMediaAuthorizations(retainedIds: readonly string[]): void {
  const retained = new Set(retainedIds.filter((id) => MEDIA_ID.test(id)))
  const current = readPersistedMedia()
  const next: MediaAuthorizationMap = {}
  for (const [id, media] of Object.entries(current)) {
    if (retained.has(id)) next[id] = media
    else ephemeralMedia.delete(id)
  }

  if (Object.keys(next).length === Object.keys(current).length) return
  store.set(MEDIA_AUTHORIZATION_KEY, next)
}

export function registerBackgroundMediaHandlers(): void {
  protocol.handle(MEDIA_SCHEME, async (request) => {
    const id = getMediaId(request.url)
    const media = id ? getAuthorizedMedia(id) : null
    if (!media || !isReadableMedia(media)) {
      return new Response('Not found', { status: 404 })
    }

    return net.fetch(pathToFileURL(media.path).toString(), {
      headers: request.headers
    })
  })

  ipcMain.handle('backgroundMedia:pick', async (event): Promise<BackgroundMedia | null> => {
    const parent = BrowserWindow.fromWebContents(event.sender)
    const dialogOptions: OpenDialogOptions = {
      properties: ['openFile'],
      filters: [{ name: 'Background media', extensions: ['jpg', 'jpeg', 'png', 'gif', 'mp4'] }]
    }
    const result = parent
      ? await dialog.showOpenDialog(parent, dialogOptions)
      : await dialog.showOpenDialog(dialogOptions)
    if (result.canceled || result.filePaths.length === 0) return null

    const filePath = validateSelectedPath(result.filePaths[0])
    const media: BackgroundMedia = {
      id: randomUUID(),
      name: path.basename(filePath),
      path: filePath,
      kind: mediaKindForPath(filePath)!
    }
    ephemeralMedia.set(media.id, media)
    store.set(MEDIA_AUTHORIZATION_KEY, {
      ...readPersistedMedia(),
      [media.id]: media
    })
    return media
  })

}
