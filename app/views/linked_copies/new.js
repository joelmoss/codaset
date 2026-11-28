// Picking another replacement redraws the preview. Without this script the Preview button does.
document.addEventListener('change', (event) => {
  event.target.closest('form[data-autosubmit-choice]')?.requestSubmit()
})
