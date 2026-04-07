(function () {
    'use strict';

    const handler = window.webkit.messageHandlers.mediaPlaybackState;
    let detected = false;

    function reportAutoplay() {
        if (detected) return;
        detected = true;
        observer.disconnect();
        handler.postMessage({ hasAutoplayVideo: true });
    }

    handler.postMessage({ hasAutoplayVideo: false });

    // Detect programmatic .play() without a user gesture.
    // isActive is transient (per-gesture), unlike hasBeenActive (sticky).
    // Native control clicks bypass this — they use internal WebKit APIs.
    const nativePlay = HTMLMediaElement.prototype.play;
    HTMLMediaElement.prototype.play = function () {
        if (this.tagName === 'VIDEO' && !navigator.userActivation?.isActive) {
            reportAutoplay();
        }
        return nativePlay.call(this);
    };

    // Detect video[autoplay] in DOM — covers HTML attributes, property
    // reflection, setAttribute, dynamic insertion, and blocked autoplay.
    const observer = new MutationObserver(function () {
        if (document.querySelector('video[autoplay]')) reportAutoplay();
    });

    observer.observe(document.documentElement, {
        childList: true,
        subtree: true,
        attributes: true,
        attributeFilter: ['autoplay']
    });
})();
