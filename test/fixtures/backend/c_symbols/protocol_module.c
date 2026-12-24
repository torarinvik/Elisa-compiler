/* Calls the two objects that include one module with functions of a protocol. */
double first_average(double first, double second);
double second_average(double first, double second);

int main(void) {
    return first_average(1.0, 3.0) == 2.0 && second_average(2.0, 6.0) == 4.0 ? 0 : 1;
}
