(() => {
  const lightbox = document.getElementById('lightbox');
  const lightboxImage = document.getElementById('lightbox-img');
  const closeButton = lightbox?.querySelector('.lightbox-close');
  const triggers = document.querySelectorAll('[data-lightbox]');

  if (!lightbox || !lightboxImage || !closeButton) return;

  let lastTrigger = null;
  let closeTimer = null;

  function openLightbox(trigger) {
    if (closeTimer) {
      window.clearTimeout(closeTimer);
      closeTimer = null;
    }
    lastTrigger = trigger;
    lightboxImage.src = trigger.dataset.lightbox || '';
    lightboxImage.alt = trigger.dataset.lightboxAlt || '';
    lightbox.hidden = false;
    requestAnimationFrame(() => lightbox.classList.add('is-open'));
    document.body.classList.add('lightbox-open');
    closeButton.focus();
  }

  function closeLightbox() {
    if (lightbox.hidden) return;
    lightbox.classList.remove('is-open');
    document.body.classList.remove('lightbox-open');
    const finish = () => {
      lightbox.hidden = true;
      lightboxImage.src = '';
      lightboxImage.alt = '';
      if (lastTrigger) lastTrigger.focus();
      lastTrigger = null;
    };
    const reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    if (reduceMotion) {
      finish();
    } else {
      closeTimer = window.setTimeout(finish, 180);
    }
  }

  triggers.forEach((trigger) => {
    trigger.addEventListener('click', () => openLightbox(trigger));
  });

  lightbox.querySelectorAll('[data-lightbox-close]').forEach((el) => {
    el.addEventListener('click', closeLightbox);
  });

  document.addEventListener('keydown', (event) => {
    if (lightbox.hidden) return;
    if (event.key === 'Escape') {
      event.preventDefault();
      closeLightbox();
    } else if (event.key === 'Tab') {
      // Only the close button is focusable inside the lightbox.
      event.preventDefault();
      closeButton.focus();
    }
  });
})();
