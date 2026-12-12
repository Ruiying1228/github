const form = document.querySelector('#login-form');
const email = document.querySelector('#email');
const password = document.querySelector('#password');
const emailError = document.querySelector('#email-error');
const passwordError = document.querySelector('#password-error');
const status = document.querySelector('#form-status');
const toggle = document.querySelector('#toggle-password');

function validate() {
  let valid = true;
  emailError.textContent = '';
  passwordError.textContent = '';
  status.textContent = '';
  email.setAttribute('aria-invalid', 'false');
  password.setAttribute('aria-invalid', 'false');
  if (!email.value.trim()) { emailError.textContent = '请输入邮箱地址。'; valid = false; }
  else if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email.value.trim())) { emailError.textContent = '请输入有效的邮箱地址。'; valid = false; }
  if (!password.value) { passwordError.textContent = '请输入密码。'; valid = false; }
  else if (password.value.length < 8) { passwordError.textContent = '密码至少需要 8 位字符。'; valid = false; }
  email.setAttribute('aria-invalid', String(Boolean(emailError.textContent)));
  password.setAttribute('aria-invalid', String(Boolean(passwordError.textContent)));
  return valid;
}

toggle.addEventListener('click', () => {
  const revealing = password.type === 'password';
  password.type = revealing ? 'text' : 'password';
  toggle.setAttribute('aria-pressed', String(revealing));
  toggle.setAttribute('aria-label', revealing ? '隐藏密码' : '显示密码');
  toggle.firstElementChild.textContent = revealing ? '隐藏' : '显示';
});

form.addEventListener('submit', (event) => {
  event.preventDefault();
  if (!validate()) {
    if (emailError.textContent) email.focus(); else password.focus();
    return;
  }
  status.textContent = '表单验证成功。此原型未连接认证服务，也不会发送或保存你的信息。';
});

email.addEventListener('input', () => { emailError.textContent = ''; email.setAttribute('aria-invalid', 'false'); status.textContent = ''; });
password.addEventListener('input', () => { passwordError.textContent = ''; password.setAttribute('aria-invalid', 'false'); status.textContent = ''; });
document.querySelector('#forgot-password').addEventListener('click', () => { status.textContent = '找回密码功能尚未接入服务。'; });
document.querySelector('#signup-link').addEventListener('click', (event) => {
  event.preventDefault();
  status.textContent = '创建账户功能尚未接入服务。';
});
