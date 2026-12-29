module FileCopiesHelper
  def file_copy_problem(copy)
    from = copy.source_file&.library&.name || "the original"
    to = copy.library.name

    case copy.problem
    when "unreadable" then "Couldn’t read from #{from}."
    when "not_allowed" then "#{from} doesn’t allow its files to be copied."
    when "source_gone" then "The original file is gone."
    when "changed" then "The original changed while it was being copied. Resuming starts again."
    when "mismatch" then "The copy didn’t match the original. Resuming starts again."
    when "no_space" then "#{to} doesn’t have enough free space."
    when "name_taken" then "#{to} already has a different file at #{copy.path}."
    when "unwritable" then "Couldn’t write to #{to}. Is its disk connected?"
    end
  end
end
