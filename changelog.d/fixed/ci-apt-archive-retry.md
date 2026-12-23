- **CI:** every package install in a Linux workflow job retries on another
  mirror after a failure or a 150-second timeout, reusing completed package
  archives (#68, #112). A semgrep rule refuses a direct `apt-get install` in a
  workflow or action.
