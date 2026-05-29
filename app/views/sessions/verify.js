const reveal = document.querySelector('[data-dev-otp-code]')

if (reveal) {
  const code = reveal.dataset.devOtpCode
  const input = document.getElementById('code')
  if (input) input.value = code
  alert('Dev OTP: ' + code)
}
