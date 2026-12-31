pub const Screen = union(enum) {
    choose,
    demo,
    level: usize,
};

pub const Action = union(enum) {
    stay,
    menu,
    demo,
    level: usize,
};
