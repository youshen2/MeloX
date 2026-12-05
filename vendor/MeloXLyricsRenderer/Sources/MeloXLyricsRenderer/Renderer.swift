#if os(iOS)
import MobileMelismaKit
#else
import MelismaKit
#endif

public typealias RendererView = LyricsView
public typealias RendererDocument = LyricsDocument
public typealias RendererGroup = LyricGroup
public typealias RendererLine = LyricLine
public typealias RendererRange = LyricRange
public typealias RendererWord = LyricWord
public typealias RendererAnnotation = LyricTextLayer
public typealias RendererConfiguration = LyricsConfiguration
public typealias RendererColor = LyricsColor
