import { app, dialog, type BrowserWindow, type MessageBoxOptions, type MessageBoxReturnValue } from 'electron'
import electronUpdater, { type UpdateInfo } from 'electron-updater'

const { autoUpdater } = electronUpdater
const UPDATE_CHECK_INTERVAL_MS = 4 * 60 * 60 * 1000
const INITIAL_UPDATE_CHECK_DELAY_MS = 15 * 1000

type UpdateCheckSource = 'automatic' | 'manual'

let getTargetWindow: () => BrowserWindow | null = () => null
let initialized = false
let checkInFlight: Promise<void> | null = null
let currentCheckSource: UpdateCheckSource = 'automatic'
let dismissedVersion: string | null = null
let downloadInProgress = false
let downloadedUpdate: UpdateInfo | null = null
let downloadPromptOpen = false
let restartPromptOpen = false

function showMessageBox(options: MessageBoxOptions): Promise<MessageBoxReturnValue> {
  const target = getTargetWindow()
  return target && !target.isDestroyed()
    ? dialog.showMessageBox(target, options)
    : dialog.showMessageBox(options)
}

function formatUpdateError(error: unknown): string {
  return error instanceof Error ? error.message : String(error)
}

async function promptToDownload(info: UpdateInfo, source: UpdateCheckSource): Promise<void> {
  if (downloadInProgress || downloadedUpdate?.version === info.version || downloadPromptOpen) return
  if (source === 'automatic' && dismissedVersion === info.version) return

  downloadPromptOpen = true
  try {
    const result = await showMessageBox({
      type: 'info',
      title: 'Write.md Update Available',
      message: `Write.md ${info.version} is available.`,
      detail: 'Download it now? You can keep writing while the update downloads.',
      buttons: ['Download', 'Later'],
      defaultId: 0,
      cancelId: 1,
      noLink: true
    })

    if (result.response !== 0) {
      dismissedVersion = info.version
      return
    }

    downloadInProgress = true
    await autoUpdater.downloadUpdate()
    downloadInProgress = false
    downloadedUpdate = info
    await promptToRestart(info)
  } catch (error) {
    downloadInProgress = false
    if (downloadedUpdate?.version === info.version) downloadedUpdate = null
    await showMessageBox({
      type: 'error',
      title: 'Update Download Failed',
      message: 'Write.md could not download the update.',
      detail: formatUpdateError(error)
    })
  } finally {
    downloadPromptOpen = false
  }
}

async function promptToRestart(info: UpdateInfo): Promise<void> {
  if (restartPromptOpen) return

  restartPromptOpen = true
  try {
    const result = await showMessageBox({
      type: 'info',
      title: 'Write.md Update Ready',
      message: `Write.md ${info.version} is ready to install.`,
      detail: 'Restart now to install it, or choose Later to install it the next time you open Write.md.',
      buttons: ['Restart Now', 'Later'],
      defaultId: 0,
      cancelId: 1,
      noLink: true
    })

    if (result.response === 0) autoUpdater.quitAndInstall()
  } finally {
    restartPromptOpen = false
  }
}

async function performUpdateCheck(source: UpdateCheckSource): Promise<void> {
  if (!app.isPackaged) {
    if (source === 'manual') {
      await showMessageBox({
        type: 'info',
        title: 'Updates Unavailable',
        message: 'Update checks are available in packaged builds of Write.md.'
      })
    }
    return
  }

  if (!initialized) return
  if (downloadedUpdate) {
    if (source === 'manual') await promptToRestart(downloadedUpdate)
    return
  }
  if (downloadInProgress) {
    if (source === 'manual') {
      await showMessageBox({
        type: 'info',
        title: 'Update In Progress',
        message: 'Write.md is already downloading an update.'
      })
    }
    return
  }

  if (checkInFlight) {
    if (source === 'manual') {
      currentCheckSource = 'manual'
      await showMessageBox({
        type: 'info',
        title: 'Checking for Updates',
        message: 'Write.md is already checking for updates.'
      })
    }
    return checkInFlight
  }

  currentCheckSource = source
  checkInFlight = autoUpdater.checkForUpdates()
    .then(async (result) => {
      if (!result) return

      const completedCheckSource = currentCheckSource
      if (result.isUpdateAvailable) {
        await promptToDownload(result.updateInfo, completedCheckSource)
      } else if (completedCheckSource === 'manual') {
        await showMessageBox({
          type: 'info',
          title: 'Write.md Is Up to Date',
          message: `Write.md ${result.updateInfo.version} is the latest version.`
        })
      }
    })
    .catch(async (error: unknown) => {
      if (currentCheckSource === 'manual') {
        await showMessageBox({
          type: 'error',
          title: 'Update Check Failed',
          message: 'Write.md could not check for updates.',
          detail: formatUpdateError(error)
        })
      }
    })
    .finally(() => {
      checkInFlight = null
    })

  return checkInFlight
}

export function checkForUpdates(): void {
  void performUpdateCheck('manual')
}

export function setupUpdater(targetWindow: () => BrowserWindow | null): void {
  getTargetWindow = targetWindow
  if (!app.isPackaged || initialized) return

  initialized = true
  autoUpdater.autoDownload = false
  autoUpdater.autoInstallOnAppQuit = true

  const initialCheck = setTimeout(() => {
    void performUpdateCheck('automatic')
  }, INITIAL_UPDATE_CHECK_DELAY_MS)
  initialCheck.unref()

  const recurringCheck = setInterval(() => {
    void performUpdateCheck('automatic')
  }, UPDATE_CHECK_INTERVAL_MS)
  recurringCheck.unref()
}
