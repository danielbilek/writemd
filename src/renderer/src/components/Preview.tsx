import ReactMarkdown from 'react-markdown'
import remarkGfm from 'remark-gfm'
import rehypeHighlight from 'rehype-highlight'
import React from 'react'

interface PreviewProps {
  content: string
}

// Custom image renderer with lazy loading and error state
const imgComponent = ({ src, alt }: { src?: string; alt?: string }): React.ReactElement => {
  return (
    <img
      src={src}
      alt={alt ?? ''}
      loading="lazy"
      onError={(e) => {
        const target = e.currentTarget as HTMLImageElement
        target.style.opacity = '0.3'
        target.style.filter = 'grayscale(1)'
        target.title = `Failed to load: ${src}`
      }}
    />
  )
}

const components = {
  img: imgComponent
}

/**
 * Live GFM preview with syntax-highlighted code blocks.
 * Used in split view alongside the editor.
 */
export function Preview({ content }: PreviewProps): React.ReactElement {
  return (
    <div className="preview-content markdown-body">
      <ReactMarkdown
        remarkPlugins={[remarkGfm]}
        rehypePlugins={[rehypeHighlight]}
        components={components}
      >
        {content || ''}
      </ReactMarkdown>
    </div>
  )
}
