// Copy buttons for the install commands. Without JavaScript or a clipboard they stay hidden and the commands can be
// selected as text.
(function () {
  if (!navigator.clipboard || !window.isSecureContext) return;
  document.querySelectorAll("button.copy[data-copy]").forEach(function (button) {
    button.hidden = false;
    button.setAttribute("aria-label", "Copy the commands");
    button.addEventListener("click", function () {
      navigator.clipboard.writeText(button.getAttribute("data-copy")).then(function () {
        button.textContent = "Copied";
        setTimeout(function () { button.textContent = "Copy"; }, 1800);
      }, function () {
        button.textContent = "Select and copy";
      });
    });
  });
})();
