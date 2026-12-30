fn collatz(n: i64) -> i64 {
    let mut steps = 0;
    for i in 1..=n {
        let mut x = i;
        while x > 1 {
            x = if x & 1 == 0 { x >> 1 } else { 3 * x + 1 };
            steps += 1;
        }
    }
    steps
}

fn sieve(n: usize) -> i64 {
    let mut marked = vec![0u8; n];
    let mut count = 0;
    for p in 2..n {
        if marked[p] == 0 {
            count += 1;
            let mut j = p * p;
            while j < n {
                marked[j] = 1;
                j += p;
            }
        }
    }
    count
}

fn dot(n: usize) -> i64 {
    let mut x = vec![0.0; 4096];
    let mut y = vec![0.0; 4096];
    for j in 0..4096 {
        x[j] = ((j + 17) & 255) as f64;
        y[j] = ((j * 17) & 255) as f64;
    }
    let mut sum = 0.0;
    for i in 0..n {
        x[i & 4095] += 1.0;
        for j in 0..4096 {
            sum += x[j] * y[j];
        }
    }
    sum as i64
}

fn main() {
    let args: Vec<_> = std::env::args().collect();
    let n: usize = args[2].parse().unwrap();
    let result = match args[1].as_str() {
        "collatz" => collatz(n as i64),
        "sieve" => sieve(n),
        "dot" => dot(n),
        _ => std::process::exit(2),
    };
    println!("{result}");
}
