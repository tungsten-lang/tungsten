# spec: compiled-rejects -- unterminated_string_position_spec.w:8:8
# spec: interpreter-rejects -- unterminated_string_position_spec.w:8:8
#
# A string without its closing quote is reported where it opens. The string
# runs on to the next quote, so the error used to point at the last quote of
# the file.

name = "bob
<< "hi"
<< "there"
