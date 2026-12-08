# Working rules

- Modular code.
- No comments.
- Minimal lines of code needed.
- No verification loop after changes.
- If something fails, stop and report it — don't work around it silently.
- All code should be optimised, responsive and should use the least amount of lines needed, without compromising security, speed or optimization.
- Never assume anything or code more than required, always ask if you are not sure about anything.
- This is going to be open to atleast 10K calls/day, so make sure the code handles everything gracefully, if not asked or you think code needs something to make it scalable - tell the user your ideas and do what the user tells.
- Never try to bloat the code, if you think something can be done in 50 lines of code, use only 50 lines, never use more.
- For data flow stuff, ask the user how will you write the data processing unit, the ETL pipleine which batch uploads and asks for data, a CPU read only data flow, so ask the user before doing anything and also tell them what you did.
