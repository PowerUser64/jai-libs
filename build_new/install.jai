// Putting a package's files in the place of the old ones, so that the old ones are there or the new ones are, whatever goes wrong.
//
// Each old file is moved aside, into the folder that the new ones were unpacked in, and then the new one moves in. The archive goes first and comes last, with the record second
// and second to last. If a move fails, all of it is undone. If the build is killed in the middle, the archive is missing, and the next run that holds the
// lock puts the old files back: tidy_after_fetches.

OLD_FILES :: "old";      // in the folder of an unpacking

// Every file's name is in the place and in `new_files`, which is a folder of the unpacking. The stamp is already there too, beside them.
install_files :: (unpacking: Owned, new_files: string, names: [] string, marker: string, to_place: Owned) -> problem: string {
    // What can be known to go wrong, before anything moves.
    for names {
        there := kind_of(to_place, it);
        if there == .UNKNOWN return tprint("a folder on the way to % is a link, or can't be opened", path_of(to_place, it));
        if there != .NOTHING && there != .FILE return tprint("% is in the way, and isn't a file", path_of(to_place, it));
    }
    problem := make_folders(unpacking, OLD_FILES);
    if problem.count return problem;

    order: [..] string;      // how the old ones leave
    array_add(*order, marker);
    array_add(*order, STAMP);
    array_add(*order, BUILT_RECORD);     // of an archive that was here before this one
    for names if it != marker array_add(*order, it);
    moved_out, moved_in: [..] string;
    for order {
        if kind_of(to_place, it) == .NOTHING continue;
        problem = move_file(to_place, it, unpacking, tprint("%/%", OLD_FILES, it));
        if problem.count break;
        array_add(*moved_out, it);
    }
    if !problem.count for names if it != marker {
        problem = move_file(unpacking, tprint("%/%", new_files, it), to_place, it);
        if problem.count break;
        array_add(*moved_in, it);
    }
    for last: string.[STAMP, marker] if !problem.count {
        problem = move_file(unpacking, ifx last == STAMP then STAMP else tprint("%/%", new_files, last), to_place, last);
        if !problem.count array_add(*moved_in, last);
    }
    if !problem.count return "";

    // Undone in the other direction. What came in goes back where it was, and then the old ones do.
    for < moved_in move_file(to_place, it, unpacking, tprint("%/%-undone", OLD_FILES, it));
    undoing := put_old_files_back(unpacking, to_place, marker);
    if undoing.count return tprint("%. And what was there before couldn't all be put back: %. It's in %", problem, undoing, path_of(unpacking, OLD_FILES));
    return tprint("%. What was there before is there again", problem);
}

// Moves what's in the "old" folder of an unpacking back where it came from. The archive is last, as until it's there the next run knows that this isn't done.
put_old_files_back :: (unpacking: Owned, to_place: Owned, marker: string) -> problem: string {
    first_problem := "";
    names: [..] string;
    old_file_names(path_of(unpacking, OLD_FILES), "", *names);
    was_there := has(names, marker);
    in_order: [..] string;
    for names if it != marker && !ends(it, "-undone") array_add(*in_order, it);
    if was_there array_add(*in_order, marker);
    for in_order {
        // With something still aside, the archive stays there too. Were it back, the next run would take this for done, and delete the rest.
        if it == marker && first_problem.count break;
        problem := move_file(unpacking, tprint("%/%", OLD_FILES, it), to_place, it, replace = true);
        if problem.count && !first_problem.count first_problem = problem;
    }
    return first_problem;
}

#scope_file

old_file_names :: (folder: string, below: string, names: *[..] string) {
    for entries_in(folder) if it.is_folder && link_at(tprint("%/%", folder, it.name)) == .NOT_A_LINK
        old_file_names(copy_string(tprint("%/%", folder, it.name)), copy_string(tprint("%1%2/", below, it.name)), names);
    for entries_in(folder) if !it.is_folder array_add(names, copy_string(tprint("%1%2", below, it.name)));
}
