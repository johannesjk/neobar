// Runs inside www.youtube.com. The player's own functions can only be reached from here, so this answers
// what video.js asks and passes its commands on. It sends nothing itself and starts nothing by itself.
(() => {
  const player = () => document.querySelector(location.pathname.startsWith('/shorts/') ? '#shorts-player' : '#movie_player');
  const attempt = (read) => { try { return read() ?? null; } catch { return null; } };

  function chapters(id) {
    const data = document.querySelector('ytd-watch-flexy')?.data;
    // While the next page loads, the old one's data is still there.
    if (data?.currentVideoEndpoint?.watchEndpoint?.videoId !== id) return [];
    const map = data.playerOverlays?.playerOverlayRenderer?.decoratedPlayerBarRenderer
      ?.decoratedPlayerBarRenderer?.playerBar?.multiMarkersPlayerBarRenderer?.markersMap ?? [];
    // The author's own chapters come before the automatic ones.
    const list = (map.find((entry) => entry.key === 'DESCRIPTION_CHAPTERS') ?? map.find((entry) => entry.value?.chapters))?.value?.chapters ?? [];
    return list.slice(0, 100).map(({ chapterRenderer: chapter }) => [
      chapter.timeRangeStartMillis / 1000,
      String(chapter.title?.simpleText ?? chapter.title?.runs?.map((run) => run.text).join('') ?? '').slice(0, 120),
    ]);
  }

  document.addEventListener('neobar-ask', () => {
    const now = player();
    const video = attempt(() => now.getVideoData());
    const response = attempt(() => now.getPlayerResponse());
    const progress = attempt(() => now.getProgressState());
    const id = String(video?.video_id ?? '');
    document.dispatchEvent(new CustomEvent('neobar-answer', { detail: JSON.stringify({
      id,
      title: String(video?.title ?? '').slice(0, 300),
      author: String(video?.author ?? '').slice(0, 300),
      isLive: video?.isLive === true,
      // Not from the media element, whose time may run on across videos and ads.
      position: progress?.current ?? null,
      duration: progress?.duration ?? null,
      captions: response?.captions?.playerCaptionsTracklistRenderer?.captionTracks?.length
        ? attempt(() => now.isSubtitlesOn()) : null,
      chapters: attempt(() => chapters(id)) ?? [],
      storyboard: response?.videoDetails?.videoId === id
        ? response.storyboards?.playerStoryboardSpecRenderer?.spec ?? null : null,
    }) }));
  });

  document.addEventListener('neobar-do', (event) => {
    const [action, value] = String(event.detail).split(':');
    const now = player();
    attempt(() => {
      if (action === 'captions') now.toggleSubtitles();
      if (action === 'rate') now.setPlaybackRate(Number(value));
      if (action === 'seek') now.seekTo(Number(value), true);
      if (action === 'play') now.playVideo();
      if (action === 'pause') now.pauseVideo();
    });
  });
})();
