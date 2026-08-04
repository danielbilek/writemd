import type { ReactElement } from 'react'
import type { BackgroundMedia } from '../../../shared/types'

interface WindowBackgroundProps {
  media: BackgroundMedia | null
}

function mediaSource(media: BackgroundMedia): string {
  return `textik-media://${encodeURIComponent(media.id)}`
}

export function WindowBackground({ media }: WindowBackgroundProps): ReactElement {
  return (
    <div className="window-background" aria-hidden="true">
      {media?.kind === 'video' ? (
        <video
          key={media.id}
          className="window-background-media"
          src={mediaSource(media)}
          autoPlay
          muted
          loop
          playsInline
        />
      ) : media ? (
        <img
          key={media.id}
          className="window-background-media"
          src={mediaSource(media)}
          alt=""
          draggable={false}
        />
      ) : null}
    </div>
  )
}
