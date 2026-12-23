local record patch
   record LineEnds
      lf: integer
      crlf: integer
      cr: integer
   end

   record Hunk
      startsrc: integer
      linessrc: integer
      starttgt: integer
      linestgt: integer
      invalid: boolean
      text: {string}
      no_newline: {integer: boolean}
      empty: boolean
      executable: boolean
   end

   enum Operation
      "edit"
      "create"
      "delete"
   end

   record Files
      source: {string}
      target: {string}
      epoch: {boolean}
      operation: {Operation}
      hunks: {{Hunk}}
      fileends: {LineEnds}
      hunkends: {LineEnds}
      valid: boolean
   end

   read_patch: function(filename: string, data?: string): Files, boolean, string
   apply_patch: function(parsed: Files, strip?: integer, create_delete?: boolean): boolean, string
end

return patch
