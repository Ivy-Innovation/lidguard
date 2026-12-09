// The page's only script: copy buttons, motion on scroll, and the hero's calm battery reading. Without it the page
// reads the same: the commands can be selected as text and every section is simply there.
(function () {
  var root = document.documentElement;
  var still = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;

  // Copy buttons stay hidden without a clipboard.
  if (navigator.clipboard && window.isSecureContext) {
    document.querySelectorAll("button.copy[data-copy]").forEach(function (button) {
      var label = button.querySelector(".copy-text") || button;
      button.hidden = false;
      button.setAttribute("aria-label", "Copy the commands");
      button.addEventListener("click", function () {
        navigator.clipboard.writeText(button.getAttribute("data-copy")).then(function () {
          label.textContent = "Copied";
          button.classList.add("done");
          setTimeout(function () { label.textContent = "Copy"; button.classList.remove("done"); }, 1800);
        }, function () {
          label.textContent = "Select and copy";
        });
      });
    });
  }

  // Sections slide in once as they reach the screen.
  if (!still && "IntersectionObserver" in window) {
    root.classList.add("js");
    var seen = new IntersectionObserver(function (entries) {
      entries.forEach(function (entry) {
        if (entry.isIntersecting) {
          entry.target.classList.add("in");
          seen.unobserve(entry.target);
        }
      });
    }, { rootMargin: "0px 0px -8% 0px", threshold: 0.12 });
    document.querySelectorAll(".reveal").forEach(function (el) { seen.observe(el); });
  }

  // The illustration's battery reading drifts a tenth of a degree at a time and stays calm.
  var temp = document.getElementById("temp");
  var mark = document.getElementById("temp-mark");
  var lo = 20, hi = 50, value = 33.2;
  function show() {
    temp.textContent = value.toFixed(1);
    mark.style.left = ((value - lo) / (hi - lo) * 100).toFixed(2) + "%";
  }
  if (temp && mark) {
    show();
    if (!still) {
      setInterval(function () {
        var step = (Math.random() < 0.5 ? -0.1 : 0.1);
        value = Math.min(33.6, Math.max(32.9, value + step));
        show();
      }, 2200);
    }
  }
})();
